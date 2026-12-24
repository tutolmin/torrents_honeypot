# Implementation Plan: pmacct

## Summary

Extend the existing `modules/pmacct` Terraform module (Additive, in-place) with a manually invoked SSH reconnaissance utility and an idempotent SQLite `targets` table. The feature follows Architecture Option C: a Bash orchestrator (`/usr/local/sbin/pmacct-ssh-scan`) handles the lock, `/tmp` safety, target extraction, prerequisite checks, and exact `nmap` NSE invocation, while a separate Python 3 helper (`/usr/local/sbin/pmacct-ssh-scan-parse`) parses the nmap XML and performs the single-transaction SQLite update.

The utility is installed through the existing `host-apply.sh` preflight/apply/rollback/verify/destroy workflow and staged under `/var/lib/pmacct/rendered/`. It is **never scheduled by cron**; the existing cron file, its schedule, and existing `pmacct-port-scan` behavior remain unchanged.

On each manual run the Bash script extracts unique IPs from `ports WHERE port = 22` into `/tmp/ips_22.txt`, runs `nmap -p22 -sV --script ssh-auth-methods --script-args="ssh.user=andrei" -iL /tmp/ips_22.txt -oX /tmp/ips_22.xml`, and invokes the Python helper. The helper parses `/tmp/ips_22.xml`, identifies unavailable hosts, and in one `BEGIN IMMEDIATE` transaction clears all port-22 `targets`, deletes all `ports`/`targets` rows for unavailable IPs, and upserts only hosts that support the `password` authentication method into `targets(ip, port, version)`.

## Infrastructure Context

| Property | Value |
|----------|-------|
| **Track** | `pmacct-update-20261224-182513` |
| **Cloud Provider** | On-prem / bare metal (single Docker host, prod only) |
| **Module Directory** | `modules/pmacct/` |
| **Architecture Option** | Option C — Bash orchestrator + separate Python 3 parser helper |
| **Change Type** | Additive |
| **Migration Required** | No |
| **State Impact** | In-place |

## Tech Stack

| Component | Version |
|-----------|---------|
| Terraform | `>= 1.6, < 2.0` |
| `hashicorp/local` | `~> 2.5` |
| `hashicorp/null` | `~> 3.2` |
| Host runtime | Bash, Python 3 (stdlib: `xml.etree.ElementTree`, `sqlite3`, `argparse`, `ipaddress`), `nmap` 7.x with NSE `ssh-auth-methods`, `sqlite3`, systemd, cron |

## File Structure

```text
modules/pmacct/
├── main.tf                                  # add staged ssh_scan_script + ssh_scan_parser; locals/triggers
├── variables.tf                             # unchanged (no new variables)
├── outputs.tf                               # unchanged outputs; managed_files includes both new scripts
├── versions.tf                              # unchanged provider/version constraints
├── README.md                                # document manual SSH utility, targets table, lock/parse/DB behavior
├── .infrakit_context.md                     # update module interface, files, resources, runtime paths, data model
├── .infrakit_changelog.md                   # append update entry after implementation
└── templates/
    ├── pmacctd.conf.tftpl                   # unchanged
    ├── pmacct-peer-maintenance.sh.tftpl     # unchanged
    ├── pmacct-port-scan.sh.tftpl            # unchanged
    ├── pmacct-peer-maintenance.cron.tftpl   # unchanged (no cron entry for manual SSH scan)
    ├── pmacctd.service.tftpl                # unchanged
    ├── pmacct-schema.sql.tftpl              # add CREATE TABLE IF NOT EXISTS targets
    ├── pmacct-ssh-scan.sh.tftpl             # NEW: lock, extraction, nmap orchestration
    ├── pmacct-ssh-scan-parse.py.tftpl       # NEW: XML parser + SQLite transaction
    └── host-apply.sh.tftpl                  # install/snapshot/rollback/verify/destroy both scripts; verify targets
```

## Input Variables Design

### New Variables

None. The feature is a manual host utility with fixed paths required by the spec.

### Existing Variables (Unchanged)

| Variable | Type | Required | Default | Mapping |
|----------|------|----------|---------|---------|
| `interface` | `string` | no | `enp3s0` | Unchanged |
| `peer_port` | `number` | no | `51414` | Unchanged |
| `sqlite_db_path` | `string` | no | `/var/lib/pmacct/peers.db` | Passed to `local_file.ssh_scan_script` template for `DB_PATH` |
| `retention_hours` | `number` | no | `168` | Unchanged |
| `cleanup_schedule` | `string` | no | `15 * * * *` | Unchanged; cron content remains unchanged |
| `pmacctd_config_path` | `string` | no | `/etc/pmacct/pmacctd.conf` | Unchanged |
| `scan_ports` | `string` | no | `"22"` | Unchanged; cron port scanner only |

### Variable-to-Resource/Argument Mapping

| Variable | Resource / Destination | Argument / Use |
|----------|------------------------|----------------|
| `var.sqlite_db_path` | `local_file.ssh_scan_script` | `templatefile(..., { metadata_header = local.metadata_header_hash, sqlite_db_path = var.sqlite_db_path, ssh_scan_parser_path = local.ssh_scan_parser_path })` |
| `local.ssh_scan_script_path` / `local.ssh_scan_parser_path` | `local_file.host_apply_script` | Template variables for install/verify/destroy paths |

## Resources to Provision

No new Terraform resource types are introduced. Existing provider resource arguments remain consistent with current module usage.

### New Terraform Resources

| # | Resource Type | Name | Arguments | Purpose |
|---|---------------|------|-----------|---------|
| 1 | `local_file` | `ssh_scan_script` | `filename = "${local.staging_dir}/pmacct-ssh-scan"`, `content = templatefile("${path.module}/templates/pmacct-ssh-scan.sh.tftpl", { metadata_header = local.metadata_header_hash, sqlite_db_path = var.sqlite_db_path, ssh_scan_parser_path = local.ssh_scan_parser_path })`, `file_permission = "0755"`, `directory_permission = "0755"` | Stage Bash SSH scan orchestrator |
| 2 | `local_file` | `ssh_scan_parser` | `filename = "${local.staging_dir}/pmacct-ssh-scan-parse"`, `content = templatefile("${path.module}/templates/pmacct-ssh-scan-parse.py.tftpl", { metadata_header = local.metadata_header_hash })`, `file_permission = "0755"`, `directory_permission = "0755"` | Stage Python XML parser / SQLite transaction helper |

### Modified Terraform Resources / Locals

| # | Element | Change | Purpose |
|---|---------|--------|---------|
| 1 | `locals` in `main.tf` | Add `ssh_scan_script_path = "/usr/local/sbin/pmacct-ssh-scan"` and `ssh_scan_parser_path = "/usr/local/sbin/pmacct-ssh-scan-parse"`; add both to `managed_files` | Track managed host paths |
| 2 | `local_file.host_apply_script` | Pass `ssh_scan_script_path` and `ssh_scan_parser_path` to updated host-apply template | Install/verify/rollback/destroy both files |
| 3 | `locals.apply_triggers` | Add both paths and `ssh_scan_script_rendered = local_file.ssh_scan_script.content_sha256`, `ssh_scan_parser_rendered = local_file.ssh_scan_parser.content_sha256` | Re-run preflight/apply when either script changes |
| 4 | `null_resource.preflight` and `null_resource.apply` | Add both new `local_file` resources to `depends_on` | Ensure staged artifacts exist before host-apply runs |
| 5 | `null_resource.destroy_pmacct` | Keep existing `depends_on` on `host_apply_script` and `apply`; destroy behavior extended inside template | Preserve destroy-time cleanup ordering |

No changes to `variables.tf`, `outputs.tf`, `versions.tf`, or `templates/pmacct-peer-maintenance.cron.tftpl`.

### New / Modified Host Artifacts

| Artifact | Action | Details |
|----------|--------|---------|
| `/var/lib/pmacct/rendered/pmacct-ssh-scan` | New staged file | Mode `0755`, metadata header comments, Bash template output |
| `/var/lib/pmacct/rendered/pmacct-ssh-scan-parse` | New staged file | Mode `0755`, metadata header comments, Python 3 template output |
| `/usr/local/sbin/pmacct-ssh-scan` | New installed utility | Root-owned, executable, module metadata header; manual invocation only |
| `/usr/local/sbin/pmacct-ssh-scan-parse` | New installed helper | Root-owned, executable, module metadata header; invoked by Bash utility |
| `/var/lib/pmacct/peers.db` | Schema additive | `CREATE TABLE IF NOT EXISTS targets (ip TEXT NOT NULL, port INTEGER NOT NULL, version TEXT NOT NULL, PRIMARY KEY (ip, port));`; existing `acct`/`peers`/`ports` data untouched |
| `/etc/cron.d/pmacct-peer-maintenance` | Unchanged | No cron entry for SSH scan utility |

### Bash Orchestrator Details (`templates/pmacct-ssh-scan.sh.tftpl`)

Define:

- Shebang `#!/usr/bin/env bash`, metadata header, comments describing manual root-only usage, `set -Eeuo pipefail`, and `PATH` including standard sbin/bin paths.
- Constants:
  - `DB_PATH="${sqlite_db_path}"` (escaped as needed for Terraform template)
  - `PARSER_PATH="${ssh_scan_parser_path}"`
  - `LOCK_FILE="/tmp/pmacct-ssh-scan.lock"`
  - `IPS_FILE="/tmp/ips_22.txt"`
  - `XML_FILE="/tmp/ips_22.xml"`
  - `SQLITE_BUSY_TIMEOUT_MS=5000`
  - `LOCK_HELD=false`, `TMP_FILE=""`.
- Helpers: `err`, `log`, `die`, `cleanup`, `require_cmd`, `validate_regular_path`, `pid_is_active`, `acquire_lock`.
- Lock protocol identical in semantics to `pmacct-port-scan`:
  - Reject symlink/non-regular lock; read PID first line trimmed.
  - Active PID → concise error to stderr, exit `3` without touching lock or other files.
  - Invalid/empty/inactive PID → remove stale lock.
  - Acquire with `umask 077` and no-clobber `( set -C; printf '%s\n' "$$" > "$LOCK_FILE" )`; set `root:root` and `0600`; retry limited attempts; ensure concurrent active lock yields exit `3`.
  - Trap `EXIT`, `HUP`, `INT`, `TERM` so lock removal and temp cleanup happen on all exits after acquisition.
- Runtime prerequisite checks: root (`id -u` == 0), commands `sqlite3`, `nmap`, `python3`, `mktemp`, `chown`, `chmod`, `mv`, `rm`, `head`, `tr`, `sleep`, `awk`, `grep`, `cat`; parser file exists/readable.
- DB validation: reject symlink/non-regular/unreadable database; verify `ports` and `targets` tables exist using `sqlite3 -bail -cmd ".timeout 5000" "$DB_PATH"`; fail clearly otherwise.
- Target extraction:
  - Create root-owned `0600` temp file under `/tmp` with `mktemp`; query `SELECT DISTINCT ip FROM ports WHERE port = 22 ORDER BY ip;` with `sqlite3 -bail -cmd ".timeout 5000" "$DB_PATH"` into temp; validate each non-empty line matches an IP character/format check (IPv4/IPv6 textual addresses, no whitespace/control/shell metacharacters); fail without modifying files/DB on invalid query or IP.
  - Reject symlink/non-regular `/tmp/ips_22.txt`; atomically move validated temp to `/tmp/ips_22.txt`; ensure root-owned `0600`.
  - Count lines with `awk`; if count is `0`, leave empty root-owned `0600` `/tmp/ips_22.txt`, log concise summary (`ssh-scan: targets=0 ... skipped=1`), release lock via trap, exit `0` without invoking `nmap` or changing DB.
- XML output preparation / nmap:
  - Reject symlink/non-regular `/tmp/ips_22.xml`; remove previous output only after validation; create atomically no-clobber root-owned `0600` file (or temp path verified) before scan.
  - Run exactly, without adding/removing scanner flags:
    ```bash
    nmap -p22 -sV --script ssh-auth-methods --script-args="ssh.user=andrei" -iL /tmp/ips_22.txt -oX /tmp/ips_22.xml
    ```
    Suppress verbose/scan stdout/stderr to `/dev/null` to avoid leaking IP lists; on non-zero nmap exit log concise error and exit non-zero without DB changes.
  - Re-validate `/tmp/ips_22.xml` is a regular non-symlink file, exists, and set/verify `root:root` mode `0600`; preserve it after parsing for diagnostics.
- Parser invocation:
  - Invoke `python3 "$PARSER_PATH" --xml /tmp/ips_22.xml --targets /tmp/ips_22.txt --db "$DB_PATH"`; propagate failure (helper rolls back transaction and prints concise error without IP list).
  - Log concise parser summary/status (counts only, no IP lists). Exit `0` on successful parse and DB update.
- No rotation semantics for `/tmp/ips_22.*` are required; each run regenerates the target list and scan XML path safely.

### Python Parser Helper Details (`templates/pmacct-ssh-scan-parse.py.tftpl`)

Define:

- Shebang `#!/usr/bin/env python3`, metadata header as `#` comments, docstring describing inputs and DB behavior.
- Use only Python standard library modules: `argparse`, `ipaddress`, `os`, `stat`, `sqlite3`, `sys`, `xml.etree.ElementTree`.
- CLI arguments: `--xml` (scan XML path), `--targets` (input target IP list), `--db` (SQLite DB path). Require all three; print usage/error to stderr and exit non-zero on bad invocation.
- File safety validation before reads/DB open:
  - Reject symlink/non-regular/unreadable XML, targets, and DB paths using `os.lstat`/`os.path`; verify XML/targets are root-owned with restrictive data mode (at minimum not symlinks/regular; Bash enforces root `0600`); fail without DB changes.
- Target list loading:
  - Read `/tmp/ips_22.txt` lines, strip whitespace/CR, skip empty; validate with `ipaddress.ip_address`; build set/list of target IPs. Ignore duplicates. If empty, exit `0` with zero counts without DB changes.
- XML parsing with `xml.etree.ElementTree`:
  - Helper to match XML local tag names (namespace-safe).
  - Iterate all `host` elements:
    - Extract IP address from `address` child `addr` attribute; prefer address whose `addr` matches a target IP (ignore MAC addresses / non-IP addr values); if multiple candidates, map all matching target-IP addresses to the same host result.
    - Determine host up: direct `status` child with `state="up"`.
    - Locate `port` child with `portid == "22"` and `protocol == "tcp"`; port open when its `state` child has `state="open"`.
    - From `service` child build version exactly as `f"{product or ''} {version or ''}".strip()` (product + version only; empty string if unknown).
    - Find `script` child with `id == "ssh-auth-methods"`; record script presence as **has_auth_methods_result**; collect method strings from all `<table>` → `<elem>` text values (strip whitespace, skip empties). Methods list may include `publickey`, `password`, etc.
  - For each target IP: classify **available** only if it has a parsed host with `status=up`, port 22 open, and the `ssh-auth-methods` script present. Otherwise **unavailable**.
  - A target candidate for insertion is available and its methods contain `password` (compare case-insensitively or exact lowercase; store only when present).
- SQLite update:
  - Open sqlite3 connection with `timeout=5.0`, `isolation_level=None`; `PRAGMA busy_timeout=5000`.
  - Verify `ports` and `targets` tables exist before modifying; fail/rollback otherwise.
  - Execute strictly one transaction:
    ```sql
    BEGIN IMMEDIATE;
    DELETE FROM targets WHERE port = 22;
    -- per unavailable target IP:
    DELETE FROM ports WHERE ip = ?;
    DELETE FROM targets WHERE ip = ?;
    -- per password-capable host:
    INSERT INTO targets(ip, port, version)
    VALUES (?, 22, ?)
    ON CONFLICT(ip, port) DO UPDATE SET version = excluded.version;
    COMMIT;
    ```
  - Use parameterized SQL for all IP/version values; never interpolate XML content into SQL.
  - On any exception in parse/validation/SQL, `ROLLBACK`, print concise error without IP lists, exit non-zero; leave DB unchanged.
  - Do not touch `acct`/`peers`; do not modify `ports` rows for reachable hosts without `password` (only unavailable hosts are deleted from `ports`).
  - Print one concise summary line with counts only: e.g. `scanned_targets=<N> available=<N> password_targets=<N> unavailable_removed=<N>`; never print IPs or XML content.

### `templates/pmacct-schema.sql.tftpl` Changes

Append after `ports` table:

```sql
CREATE TABLE IF NOT EXISTS targets (
    ip TEXT NOT NULL,
    port INTEGER NOT NULL,
    version TEXT NOT NULL,
    PRIMARY KEY (ip, port)
);
```

Existing `acct`, `peers`, `ports` definitions and data remain compatible; re-running schema is idempotent and preserves rows. No `checked_at` or `auth_methods` column is added to `targets`.

### `templates/host-apply.sh.tftpl` Changes

- Add template variables/constants:
  - `SSH_SCAN_SCRIPT_PATH="${ssh_scan_script_path}"`
  - `SSH_SCAN_PARSER_PATH="${ssh_scan_parser_path}"`
  - `STAGED_SSH_SCAN="$STAGING_DIR/pmacct-ssh-scan"`
  - `STAGED_SSH_SCAN_PARSER="$STAGING_DIR/pmacct-ssh-scan-parse"`
- Preflight:
  - `require_cmd python3` in addition to existing prerequisites.
  - Require staged `pmacct-ssh-scan` and `pmacct-ssh-scan-parse` files exist.
  - `check_final_path "$SSH_SCAN_SCRIPT_PATH" "ssh scan script"` and `check_final_path "$SSH_SCAN_PARSER_PATH" "ssh scan parser"` to reject symlinks/non-regular/unowned files.
  - Leave existing cron, schema, config, scanner, interface, and SQLite checks intact.
- Snapshot/rollback:
  - `snapshot_file ssh_scan "$SSH_SCAN_SCRIPT_PATH"` and `snapshot_file ssh_scan_parser "$SSH_SCAN_PARSER_PATH"`.
  - Restore both in `rollback_apply` via `restore_snapshot_file`.
- Apply:
  - `install_atomic "$STAGED_SSH_SCAN" "$SSH_SCAN_SCRIPT_PATH" 0755`
  - `install_atomic "$STAGED_SSH_SCAN_PARSER" "$SSH_SCAN_PARSER_PATH" 0755`
  - Keep existing service stop before schema application and restart after; schema creates `targets` idempotently.
- Verify:
  - `file_is_module_owned` and `[ -x ... ]` for both new paths.
  - Python syntax check without writing bytecode/cache: e.g. `python3 -c 'import ast,sys; ast.parse(open(sys.argv[1], "rb").read(), filename=sys.argv[1])' "$SSH_SCAN_PARSER_PATH"`.
  - Optionally `bash -n "$SSH_SCAN_SCRIPT_PATH"` for installed Bash script.
  - Existing cron assertions remain unchanged (no new cron requirement).
  - SQLite required tables query now expects `acct`, `peers`, `ports`, `targets`.
  - Verify `targets` columns exact order `ip`, `port`, `version` via `pragma_table_info('targets')`.
  - Verify composite primary key `(ip, port)` in order via `SELECT name FROM pragma_table_info('targets') WHERE pk > 0 ORDER BY pk;` equals `ip\nport`.
  - Keep existing `ports` columns/PK, `acct` columns, `peers` checks, quick_check, count health check, service enabled/active checks.
- Destroy:
  - Include both new script paths in symlink/regular/module-owned validation and module-owned removal loop; preserve SQLite database and existing behavior.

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
| `managed_files` | `local.managed_files` | Existing list now includes `/usr/local/sbin/pmacct-ssh-scan` and `/usr/local/sbin/pmacct-ssh-scan-parse` |

## Tagging Strategy

`local_file` and `null_resource` do not support cloud tags. Every generated host artifact, including both new scripts, must include the project `local.required_metadata` header comments in deterministic sorted order:

```text
# environment=prod
# managed-by=terraform
# project=torrent-performance-optimization
```

The Python helper uses `#` comments for the same metadata header. SQL schema uses `-- ` prefix; shell/systemd/cron use `# `. No other tagging mechanism applies to this on-prem host module.

## Implementation Phases

1. **`templates/pmacct-ssh-scan.sh.tftpl`** — Implement Bash orchestrator: metadata header, root/prerequisite checks, lock protocol, DB/table validation, `ports WHERE port=22` target extraction with symlink/non-regular rejection and atomic root-owned `0600` file, exact nmap command with root-owned `0600` XML output, parser invocation, concise logging, guaranteed cleanup.
2. **`templates/pmacct-ssh-scan-parse.py.tftpl`** — Implement Python 3 helper: path safety checks, target IP loading/validation, namespace-safe XML parsing for host status/port 22/service version/`ssh-auth-methods` elements, availability classification, single `BEGIN IMMEDIATE` transaction with port-22 targets clear + unavailable deletions + password-target upsert, parameterized SQL, rollback on errors, counts-only output.
3. **`templates/pmacct-schema.sql.tftpl`** — Append idempotent `targets` table.
4. **`templates/host-apply.sh.tftpl`** — Add new paths/template variables, `python3` prerequisite, staged existence/final-path checks, snapshot/rollback/install/verify/destroy for both new files, `targets` columns/PK verification, Python syntax check, keep cron unchanged.
5. **`main.tf`** — Add path locals and `managed_files` entries; render `local_file.ssh_scan_script` and `local_file.ssh_scan_parser`; pass paths to host-apply template; extend `apply_triggers` and `depends_on`.
6. **Documentation** — Update `modules/pmacct/README.md`, `modules/pmacct/.infrakit_context.md`; append entry to `modules/pmacct/.infrakit_changelog.md`.
7. **Validation and tests** — Run `terraform fmt -check -recursive`, isolated init/validate, rendered `bash -n` / Python syntax checks, functional lock/extraction/nmap-failure/symlink/parser/DB/cleanup tests with backed-up `/tmp` paths and temp DB, and live apply verification.
8. **Track registry** — Update `.infrakit_tracks/tracks.md` status after plan/implementation.

## Constraints from coding-style.md

- Keep resources in `main.tf`, variables in `variables.tf`, outputs in `outputs.tf`, version constraints in `versions.tf`; no backend or provider blocks in module.
- Use `snake_case` Terraform identifiers and kebab-case host artifact names (`pmacct-ssh-scan`, `pmacct-ssh-scan-parse`).
- Preserve pessimistic provider constraints (`~>`); no new providers, no Transmission/container/settings changes.
- Include metadata headers on every generated host script and artifact.
- Never hardcode secrets, passwords, or API keys.
- Do not add network listeners or public exposure; utility only runs outbound nmap probes on manual invocation.
- Preserve existing SQLite `acct`/`peers`/`ports` data, module ownership checks, transactional rollback, and rollback/destroy safety.
- Do not overwrite package-owned or unowned host files; preflight/verify must refuse symlinks and unowned files.
- Do not modify cron schedule/content or existing `pmacct-port-scan` behavior.
- Beware Terraform template interpolation (`${...}`/`%{...}`) in Bash/Python templates: escape Bash literals as `$${...}` where existing templates do, and avoid accidental `${` sequences in Python code.

## Notes

### Known Challenges

- `/tmp` paths are predictable: use no-clobber lock acquisition, reject symlinks/non-regular files for `/tmp/pmacct-ssh-scan.lock`, `/tmp/ips_22.txt`, `/tmp/ips_22.xml`, and temp SQLite/SQL files; write root-owned `0600` files atomically and never follow symlinks.
- Lock cleanup must occur on every normal/error exit after acquisition, while active-lock exit `3` must not modify existing lock or files.
- Nmap XML parsing must handle namespaces/local tag names, missing port/script/service nodes, MAC address elements, multiple address elements, and empty `<elem>` text; invalid/missing XML must fail without DB changes.
- XML values must never be interpolated into SQL; Python `sqlite3` parameterized statements are mandatory.
- The nmap command must be exactly the specified NSE invocation (no path/argument drift); output must be root-owned `0600` and failures must abort before DB changes.
- `targets` must have only `ip`, `port`, `version` and composite PK `(ip, port)`; no timestamp/auth methods. Only `password`-capable hosts are inserted; old port-22 targets are cleared each run; unavailable IPs are removed from both `ports` and `targets` (all rows for that IP).
- Functional tests using fixed `/tmp` paths and live SQLite DB must back up `/tmp/ips_22.txt`, `/tmp/ips_22.xml`, `/tmp/pmacct-ssh-scan.lock`, and a copy of `/var/lib/pmacct/peers.db` before testing, and restore any live state; do not disturb existing cron or `/tmp` files used by `pmacct-port-scan`.
- Live host has `/etc/pmacct/pmacctd-peer.conf` configured via `pmacctd_config_path`; do not overwrite package-owned `/etc/pmacct/pmacctd.conf`.
- Existing live `pmacctd.service` must remain active/enabled after noise-free schema apply; host-apply already stops service during schema update and restarts it.

### Design Decisions

- Option C separates Bash host-file/lock/nmap safety from Python XML/SQLite logic; both are staged/transactionally installed by existing host-apply.
- No Terraform variables/outputs are added; paths are fixed by spec and discoverable through `managed_files`/README/context.
- `targets` stores current password-capable hosts only; clearing `targets WHERE port=22` before inserting current candidates guarantees no stale targets while keeping the operation within one transaction.
- Reachable hosts without `password` stay in `ports` (open port 22) but are absent from `targets`; unavailable hosts are removed from both tables.
- Manual-only utility: no cron template edit and no cron verification changes.

## Acceptance Tests (Implementation Validation)

- `terraform fmt -check -recursive`
- Isolated `terraform init -backend=false` and `terraform validate` on a temp copy of `modules/pmacct` respecting provider cache/lock config
- Render templates and verify metadata headers; `bash -n` on rendered `pmacct-ssh-scan` and `host-apply.sh`; `python3 -m py_compile`/`ast.parse` on rendered `pmacct-ssh-scan-parse` (without leaving bytecode in managed tree); `sh -n` on rendered cron unchanged
- Functional tests with temp SQLite DB and controlled `/tmp` fixtures (after backup/restore of existing `/tmp/ips_22.*` and lock):
  - active lock PID → exit `3`, lock and files untouched; stale/invalid lock → removed, proceeds; lock removed on success and error exits;
  - ports port-22 extraction produces sorted unique `/tmp/ips_22.txt` root `0600`; no port-22 rows → empty file, skip nmap, exit `0`, DB unchanged; symlink/non-regular input/output/lock paths rejected;
  - fake nmap failure (or non-zero stub) → non-zero exit, no DB changes, lock cleaned up; verify exact nmap args used (`-p22 -sV --script ssh-auth-methods --script-args="ssh.user=andrei" -iL /tmp/ips_22.txt -oX /tmp/ips_22.xml`);
  - XML fixture with up/open/password host → upserted into `targets` with `version` product+version; host with only `publickey` → absent from `targets` but remains in `ports`; host down / port closed / missing script → deleted from both `ports` and `targets`; stale port-22 target cleared when no longer password-capable; pre-existing `targets` port-22 rows cleared; existing `acct`/`peers` and unrelated rows preserved; no timestamp/auth_methods columns;
  - invalid/malformed XML → non-zero exit, transaction rolled back, no DB changes; parser never prints IP list.
- Live apply using existing module configuration (`-var 'pmacctd_config_path=/etc/pmacct/pmacctd-peer.conf'`) and verify both installed scripts root-owned executable, cron file byte-identical/unchanged (no SSH scanner entry), `targets` table columns/PK valid, existing `acct`/`peers`/`ports` data preserved, and `pmacctd.service` active/enabled.
