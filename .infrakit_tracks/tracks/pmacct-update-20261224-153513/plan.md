# Implementation Plan: pmacct

## Summary

Extend the existing `modules/pmacct` Terraform module (Additive, in-place) with a locked, cron-driven nmap port scanner and an idempotent SQLite `ports` table. The scanner is rendered as a new staged host script, installed transactionally at `/usr/local/sbin/pmacct-port-scan` through the existing `host-apply.sh` preflight/apply/rollback/destroy orchestrator, and invoked from the existing maintenance cron line immediately after `maintain` and `export --window 1h --output /tmp/ips.txt`.

The scanner rotates `/tmp/ips_pending.txt` → `/tmp/ips_checked.txt` and `/tmp/ips.txt` → `/tmp/ips_pending.txt`, enforces a PID lock at `/tmp/pmacct-port-scan.lock` (active lock exits `3`, stale lock is removed), runs `sudo nmap -Pn -p "$SCAN_PORTS" -d -n -iL /tmp/ips_pending.txt --excludefile /tmp/ips_checked.txt -T4 -oG /tmp/nmap.out`, parses all `open/tcp` entries from grepable output, and upserts `(ip, port, checked_at)` rows into SQLite `ports` in one transaction.

## Infrastructure Context

| Property | Value |
|----------|-------|
| **Track** | `pmacct-update-20261224-153513` |
| **Cloud Provider** | On-prem / bare metal (single Docker host, prod only) |
| **Module Directory** | `modules/pmacct/` |
| **Architecture Option** | Option A — separate staged script + existing host-apply/cron |
| **Change Type** | Additive |
| **Migration Required** | No |
| **State Impact** | In-place |

## Tech Stack

| Component | Version |
|-----------|---------|
| Terraform | `>= 1.6, < 2.0` |
| `hashicorp/local` | `~> 2.5` |
| `hashicorp/null` | `~> 3.2` |
| Host runtime | Bash, `nmap` 7.x, `sudo`, `sqlite3`, cron, `logger`, systemd, `ip` |

## File Structure

```text
modules/pmacct/
├── main.tf                                  # render new scanner local_file; new locals/triggers
├── variables.tf                             # add scan_ports string variable (default "22")
├── outputs.tf                               # unchanged outputs; managed_files includes new script
├── versions.tf                              # unchanged provider/version constraints
├── README.md                                # document scanner, scan_ports, lock, ports table
├── .infrakit_context.md                     # update module contract/interface/data model
├── .infrakit_changelog.md                   # append update entry after implementation
└── templates/
    ├── pmacctd.conf.tftpl                   # unchanged
    ├── pmacct-schema.sql.tftpl              # add CREATE TABLE IF NOT EXISTS ports
    ├── pmacct-peer-maintenance.sh.tftpl     # unchanged
    ├── pmacctd.service.tftpl                # unchanged
    ├── pmacct-peer-maintenance.cron.tftpl   # append scanner command after maintain/export
    ├── pmacct-port-scan.sh.tftpl            # NEW: lock/rotate/nmap/parse/upsert script
    └── host-apply.sh.tftpl                  # stage/snapshot/restore/install/verify/destroy scanner; verify ports table + cron
```

## Input Variables Design

### New Variable

| Variable | Type | Required | Default | Description | Validation |
|----------|------|----------|---------|-------------|------------|
| `scan_ports` | `string` | no | `"22"` | nmap `-p` port specification passed to the scanner; supports nmap syntax such as `22`, `22,80,443`, `8000-8100`, `22,80-82,443`. | None, per spec/waiver S1; operator is responsible for valid syntax. Examples are documented as comments in the scanner script. |

### Existing Variables (Unchanged)

| Variable | Type | Required | Default | Mapping |
|----------|------|----------|---------|---------|
| `interface` | `string` | no | `enp3s0` | Unchanged |
| `peer_port` | `number` | no | `51414` | Unchanged |
| `sqlite_db_path` | `string` | no | `/var/lib/pmacct/peers.db` | Passed to scanner template for `ports` upserts |
| `retention_hours` | `number` | no | `168` | Unchanged |
| `cleanup_schedule` | `string` | no | `15 * * * *` | Preserved for combined maintenance/export/scan cron line |
| `pmacctd_config_path` | `string` | no | `/etc/pmacct/pmacctd.conf` | Unchanged |

### Variable-to-Resource/Argument Mapping

| Variable | Resource / Destination | Argument / Use |
|----------|------------------------|----------------|
| `var.scan_ports` | `local_file.port_scan_script` | `templatefile(..., { scan_ports = var.scan_ports })` |
| `var.sqlite_db_path` | `local_file.port_scan_script` | `templatefile(..., { sqlite_db_path = var.sqlite_db_path })` |
| `var.cleanup_schedule` | `local_file.maintenance_cron` | `templatefile(..., { cleanup_schedule = var.cleanup_schedule })` |

## Resources to Provision

No new Terraform resource types are introduced. Existing provider resource arguments are verified against the pinned providers and current module usage.

### New Terraform Resource

| # | Resource Type | Name | Arguments | Purpose |
|---|---------------|------|-----------|---------|
| 1 | `local_file` | `port_scan_script` | `filename = "${local.staging_dir}/pmacct-port-scan"`, `content = templatefile("${path.module}/templates/pmacct-port-scan.sh.tftpl", { metadata_header = local.metadata_header_hash, sqlite_db_path = var.sqlite_db_path, scan_ports = var.scan_ports })`, `file_permission = "0755"`, `directory_permission = "0755"` | Stage rendered locked port-scan script for transactional host apply |

### Modified Terraform Resources / Locals

| # | Element | Change | Purpose |
|---|---------|--------|---------|
| 1 | `locals` in `main.tf` | Add `port_scan_script_path = "/usr/local/sbin/pmacct-port-scan"`; add it to `managed_files` | Expose managed path and track ownership |
| 2 | `local_file.maintenance_cron` | Pass `port_scan_script_path` and `ips_export_path` to updated cron template | Append scanner to same cron line after `maintain` and `export` |
| 3 | `local_file.host_apply_script` | Pass `port_scan_script_path` to updated host-apply template | Install/verify/rollback/destroy scanner |
| 4 | `locals.apply_triggers` | Add `scan_ports`, `port_scan_script_rendered = local_file.port_scan_script.content_sha256`, and `port_scan_script_path` | Re-run preflight/apply when scanner content or port configuration changes |
| 5 | `null_resource.preflight` and `null_resource.apply` | Add `local_file.port_scan_script` to `depends_on` | Ensure staged scanner exists before host-apply runs |
| 6 | `null_resource.apply` | Trigger on new scanner hash and `scan_ports` | Re-apply when scanner changes |
| 7 | `null_resource.destroy_pmacct` | `depends_on` already includes `host_apply_script`; destroy behavior extended inside template | Preserve destroy-time cleanup ordering |

### New / Modified Host Artifacts

| Artifact | Action | Details |
|----------|--------|---------|
| `/var/lib/pmacct/rendered/pmacct-port-scan` | New staged file | Mode `0755`, metadata header comments, rendered from new template |
| `/usr/local/sbin/pmacct-port-scan` | New installed script | Root-owned, executable, module metadata header |
| `/etc/cron.d/pmacct-peer-maintenance` | Modified | Same `cleanup_schedule`; append scanner invocation after `maintain` and `export`, piping output/errors through `/usr/bin/logger -t pmacct-peer-maintenance` |
| `/var/lib/pmacct/peers.db` | Schema additive | `CREATE TABLE IF NOT EXISTS ports (ip TEXT NOT NULL, port INTEGER NOT NULL, checked_at INTEGER NOT NULL, PRIMARY KEY (ip, port));`; existing `acct`/`peers` data untouched |

### New Scanner Template Implementation Details

`templates/pmacct-port-scan.sh.tftpl` will define:

- Metadata header comments and `set -Eeuo pipefail`; `PATH` includes standard sbin/bin paths.
- Constants:
  - `DB_PATH="${sqlite_db_path}"`
  - `SCAN_PORTS="${scan_ports}"` (no validation; nmap syntax examples in comments)
  - `LOCK_FILE="/tmp/pmacct-port-scan.lock"`
  - `IPS_FILE="/tmp/ips.txt"`
  - `PENDING_FILE="/tmp/ips_pending.txt"`
  - `CHECKED_FILE="/tmp/ips_checked.txt"`
  - `NMAP_OUT="/tmp/nmap.out"`
  - `SQLITE_BUSY_TIMEOUT_MS=5000`
  - `LOCK_RELEASED=false`/trap state.
- Lock protocol:
  - Reject symlink/non-regular existing lock; read PID from regular file.
  - If PID is an active process, print concise error and exit `3` without modifying lock or other files.
  - If PID is absent/invalid/inactive, remove stale lock.
  - Acquire atomically with no-clobber/`umask 077` and root ownership, mode `0600`; handle concurrent acquisition race (if beat to lock by an active process, exit `3`).
  - Install `EXIT`/`INT`/`TERM` cleanup trap that removes only the lock file after acquisition (normal and error exits).
- Safe `/tmp` handling:
  - Reject symlinks/non-regular files for `/tmp/ips.txt`, `/tmp/ips_pending.txt`, `/tmp/ips_checked.txt`, `/tmp/nmap.out` before use.
  - Create/rotate files atomically via root-owned `0600` temporary files in `/tmp` or equivalent install/move pattern; never follow symlink destinations.
  - Ensure rotated `/tmp/ips_checked.txt`, `/tmp/ips_pending.txt`, and resulting `/tmp/nmap.out` are root-owned mode `0600`.
- Rotation and skip behavior:
  - If `/tmp/ips_pending.txt` exists, copy it over `/tmp/ips_checked.txt`; if missing, create empty `/tmp/ips_checked.txt`.
  - If `/tmp/ips.txt` is missing, log a concise error, release lock, and exit non-zero without invoking nmap.
  - Copy `/tmp/ips.txt` over `/tmp/ips_pending.txt`.
  - If pending is empty or contains no non-empty IP line remaining after excluding `/tmp/ips_checked.txt`, skip nmap, release lock, and exit `0`.
- Scan invocation:
  - Verify runtime prerequisites (`sudo`, `nmap`, `sqlite3`, core utilities) or fail clearly.
  - Run exactly:
    ```bash
    sudo nmap -Pn -p "$SCAN_PORTS" -d -n -iL /tmp/ips_pending.txt --excludefile /tmp/ips_checked.txt -T4 -oG /tmp/nmap.out
    ```
  - Write output to `/tmp/nmap.out` with restrictive root-owned permissions and reject symlink output.
- Parsing and SQLite persistence:
  - Parse grepable `/tmp/nmap.out` lines matching `Host: <IP> ()  Ports: ...`; extract every `<PORT>/open/tcp/...` token (ignore closed/filtered/open|filtered entries).
  - Validate extracted IP and numeric port before SQL construction; collect `(ip, port)` pairs.
  - Use one `sqlite3 -bail -cmd ".timeout 5000"` transaction (`BEGIN IMMEDIATE; ... COMMIT;`) that executes:
    ```sql
    INSERT INTO ports(ip, port, checked_at)
    VALUES (<ip>, <port>, <timestamp>)
    ON CONFLICT(ip, port) DO UPDATE SET checked_at = excluded.checked_at;
    ```
  - Use a single Unix timestamp (`date -u +%s`) per scan for `checked_at`.
  - Empty open-port result still succeeds (exit `0`) after a valid scan/parse.
  - Preserve `acct`/`peers` data; fail non-zero on SQLite error with lock cleanup.
- Logging:
  - Emit concise status/error lines only (`port-scan: scanned_hosts=... open_ports=... upserted=... skipped=...` or error text); never emit the IP list to stdout/stderr/logger.
  - Cron pipes scanner output through `/usr/bin/logger -t pmacct-peer-maintenance`.

### `templates/pmacct-schema.sql.tftpl` Changes

Append after `peers` index:

```sql
CREATE TABLE IF NOT EXISTS ports (
    ip TEXT NOT NULL,
    port INTEGER NOT NULL,
    checked_at INTEGER NOT NULL,
    PRIMARY KEY (ip, port)
);
```

Existing `acct` and `peers` schema remain byte-for-byte compatible in behavior; re-running schema is idempotent and preserves rows.

### `templates/pmacct-peer-maintenance.cron.tftpl` Changes

Keep single cron line/schedule; append scanner after export:

```text
${cleanup_schedule} root ${maintenance_script_path} maintain 2>&1 | /usr/bin/logger -t pmacct-peer-maintenance; ${maintenance_script_path} export --window 1h --output ${ips_export_path} 2>&1 | /usr/bin/logger -t pmacct-peer-maintenance; ${port_scan_script_path} 2>&1 | /usr/bin/logger -t pmacct-peer-maintenance
```

No separate cron record is created, preserving deterministic order (`maintain` → `export` → `port-scan`).

### `templates/host-apply.sh.tftpl` Changes

- Add `PORT_SCAN_SCRIPT_PATH="${port_scan_script_path}"`, `STAGED_PORT_SCAN="$STAGING_DIR/pmacct-port-scan"`.
- Preflight:
  - `require_cmd nmap`, `require_cmd sudo` in addition to existing prerequisites.
  - Require staged scanner file exists.
  - `check_final_path "$PORT_SCAN_SCRIPT_PATH" "port scan script"` to reject symlink/non-regular/unowned existing files.
  - Keep existing checks for interface, cron service, pmacct SQLite capability, schema, config, maintenance script, unit, cron.
- Snapshot/rollback:
  - `snapshot_file port_scan "$PORT_SCAN_SCRIPT_PATH"`.
  - `restore_snapshot_file port_scan "$PORT_SCAN_SCRIPT_PATH"` in `rollback_apply`.
- Apply:
  - `install_atomic "$STAGED_PORT_SCAN" "$PORT_SCAN_SCRIPT_PATH" 0755`.
  - Schema application continues via `sqlite3 < "$STAGED_SCHEMA"` so `ports` is created idempotently in existing DB.
- Verify:
  - `file_is_module_owned "$PORT_SCAN_SCRIPT_PATH"` and `[ -x "$PORT_SCAN_SCRIPT_PATH" ]`.
  - Existing cron assertions plus check scanner invocation is present after export commands, including `PORT_SCAN_SCRIPT_PATH` and `logger -t pmacct-peer-maintenance`.
  - SQLite table query now requires `acct`, `peers`, `ports`.
  - Verify `ports` columns exact order `ip`, `port`, `checked_at` via `pragma_table_info('ports')`.
  - Verify composite primary key includes `ip` and `port` in that order (`SELECT name FROM pragma_table_info('ports') WHERE pk > 0 ORDER BY pk;` equals `ip\nport`).
- Destroy:
  - Include `$PORT_SCAN_SCRIPT_PATH` in symlink/regular/module-owned checks and module-owned file removal loop; preserve SQLite database as before.
- State file: keep existing state JSON keys and write behavior; no new required output/state contract.

## Output Values Design

No new outputs are added. Existing outputs remain compatible:

| Output | Source | Description |
|--------|--------|-------------|
| `pmacctd_config_path` | `var.pmacctd_config_path` | Unchanged |
| `sqlite_db_path` | `var.sqlite_db_path` | Unchanged |
| `maintenance_script_path` | `local.maintenance_script_path` | Unchanged |
| `cron_file_path` | `local.cron_file_path` | Unchanged |
| `cleanup_schedule` | `try(local.runtime_state.cleanup_schedule, var.cleanup_schedule)` | Unchanged |
| `retention_hours` | `try(local.runtime_state.retention_hours, var.retention_hours)` | Unchanged |
| `pmacctd_service_enabled` | `try(local.runtime_state.pmacctd_service_enabled, false)` | Unchanged |
| `host_changes_applied` | `try(local.runtime_state.host_changes_applied, false)` | Unchanged |
| `managed_files` | `local.managed_files` | Existing list now includes `/usr/local/sbin/pmacct-port-scan` |

## Tagging Strategy

`local_file` and `null_resource` do not support cloud tags. Every generated host artifact (including the new scanner script, schema, cron file, and host-apply script) must include the project `local.required_metadata` header comments in deterministic sorted order:

```text
# environment=prod
# managed-by=terraform
# project=torrent-performance-optimization
```

SQL schema uses `-- ` comment prefix; shell/cron/systemd use `# `. No other tagging mechanism applies to this on-prem host module.

## Implementation Phases

1. **`variables.tf`** — Add `scan_ports` (`string`, default `"22"`, description, no validation block).
2. **`templates/pmacct-port-scan.sh.tftpl`** — Implement scanner with lock protocol, symlink/non-regular rejection, atomic root-owned `0600` rotation/output, nmap invocation, grepable parser, SQLite `ports` upsert transaction, concise logging, and guaranteed lock cleanup.
3. **`templates/pmacct-schema.sql.tftpl`** — Add idempotent `ports` table.
4. **`templates/pmacct-peer-maintenance.cron.tftpl`** — Append scanner invocation and logger pipeline to existing cron line.
5. **`templates/host-apply.sh.tftpl`** — Add staged scanner path, preflight `nmap`/`sudo` and ownership checks, snapshot/rollback/install/destroy handling, cron scanner assertion, and `ports` table column/PK verification.
6. **`main.tf`** — Add `port_scan_script_path` local and `managed_files` entry; render `local_file.port_scan_script`; pass new template inputs to cron and host-apply; extend `apply_triggers` and `depends_on`.
7. **Documentation** — Update `modules/pmacct/README.md`, `modules/pmacct/.infrakit_context.md`, and append `modules/pmacct/.infrakit_changelog.md` entry.
8. **Validation and tests** — Run fmt/isolated init+validate, render and `bash -n` check scripts, functional tests for lock/rotation/missing-empty/parser/upsert/symlink rejection, and live apply verification.
9. **Track registry** — Update `.infrakit_tracks/tracks.md` status after implementation completes.

## Constraints from coding-style.md

- Keep all resources in `main.tf`, variables in `variables.tf`, outputs in `outputs.tf`, provider/version constraints in `versions.tf`; no backend or provider blocks in the module.
- Use `snake_case` Terraform identifiers and kebab-case host artifact names (`pmacct-port-scan`, existing paths unchanged).
- Preserve pessimistic provider constraints (`~>`); do not introduce `kreuzwerker/docker` or modify Transmission container/settings.
- Include metadata headers on every generated host file/script/cron artifact.
- **Never** hardcode secrets, passwords, or API keys.
- Do not add network listeners or public exposure; scanner only initiates outbound nmap probes from existing host cron.
- Preserve existing SQLite `acct`/`peers` data, module ownership checks, transactional rollback, and rollback/destroy safety.
- Do not overwrite package-owned or unowned host files; preflight/verify must continue refusing symlinks and unowned files.

## Notes

### Known Challenges

- `/tmp` paths are predictable: script must use no-clobber lock acquisition, reject symlinks/non-regular files, and write rotated/output files as root-owned `0600` without following symlinks.
- `scan_ports` is intentionally unvalidated per spec/waiver S1; script must pass it as a quoted `-p "$SCAN_PORTS"` argument and document valid nmap syntax in comments, while operator remains responsible for syntax.
- Nmap grepable output may include host lines without `Ports:` or entries for non-`open/tcp` states; parser must only emit valid `open/tcp` pairs.
- Lock cleanup must occur on every normal/error exit after acquisition, while active-lock exit `3` must not modify existing lock or files.
- Existing live host uses `/etc/pmacct/pmacctd-peer.conf` via `pmacctd_config_path`; do not overwrite package-owned `/etc/pmacct/pmacctd.conf`.
- Tests using fixed `/tmp` paths must back up/restore any existing `/tmp/ips.txt`, `/tmp/ips_pending.txt`, `/tmp/ips_checked.txt`, `/tmp/nmap.out`, and lock file, or run in controlled fixtures without disrupting live cron data.

### Design Decisions

- Separate staged scanner script (Option A) keeps nmap scanning isolated from SQLite maintenance CLI while reusing existing transactional host-apply/rollback/cron model.
- Single cron line guarantees scanner runs immediately after `export --window 1h --output /tmp/ips.txt` at the same schedule (`cleanup_schedule`).
- `ports` is added to existing `sqlite_db_path`; `PRIMARY KEY (ip, port)` makes upsert deterministic and preserves history only as latest `checked_at`.
- Missing `/tmp/ips_pending.txt` creates empty `/tmp/ips_checked.txt`; missing `/tmp/ips.txt` fails non-zero; empty/no-remaining-IP pending skips nmap and exits `0`.
- Existing outputs remain unchanged; new script path is discoverable through `managed_files` and documentation.

## Acceptance Tests (Implementation Validation)

- `terraform fmt -check -recursive`
- Isolated `terraform init -backend=false` and `terraform validate` (copy module to temp directory so local provider cache/lock config is respected)
- Render module/locally verify templates, then `bash -n` on rendered `pmacct-port-scan`, `host-apply.sh`, and `sh -n` on rendered cron file
- Functional tests with temporary SQLite DB and controlled `/tmp` fixtures:
  - active lock PID → exit `3`, lock and files untouched;
  - stale/invalid lock → removed and scan continues;
  - rotation pending→checked and ips→pending, missing pending creates empty checked, missing ips exits non-zero;
  - empty pending or all IPs excluded → nmap skipped, exit `0`;
  - parser extracts all `open/tcp` ports and ignores closed/filtered;
  - SQLite upsert inserts then updates `checked_at` on conflict, preserving existing `acct`/`peers`;
  - symlink/non-regular `/tmp` path rejection; script lock cleaned up on errors.
- Live apply using existing module configuration (`-var 'pmacctd_config_path=/etc/pmacct/pmacctd-peer.conf'`) and verify service, cron contains scanner command, `ports` table columns/PK exist, existing data preserved, script installed root-owned executable.
