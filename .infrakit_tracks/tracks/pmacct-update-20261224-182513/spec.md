# Update Specification: pmacct

## Change Overview

| Property | Value |
|----------|-------|
| **Change Type** | Additive |
| **Migration Required** | No |
| **State Impact** | In-place |

## Existing Module (Current State)

**Provider**: `hashicorp/local ~> 2.5`, `hashicorp/null ~> 3.2` (on-prem bare-metal single host; Terraform `>= 1.6, < 2.0`)

**Variables (Current):**

| Variable | Type | Required | Description |
|----------|------|----------|-------------|
| `interface` | `string` | no (default `enp3s0`) | Network interface monitored by `pmacctd` |
| `peer_port` | `number` | no (default `51414`) | Destination TCP port used in the SYN-attempt BPF filter |
| `sqlite_db_path` | `string` | no (default `/var/lib/pmacct/peers.db`) | Absolute path to the local SQLite database |
| `retention_hours` | `number` | no (default `168`) | Hours to retain peer rows before cleanup |
| `cleanup_schedule` | `string` | no (default `15 * * * *`) | Five-field cron schedule for maintenance/export/port scan |
| `pmacctd_config_path` | `string` | no (default `/etc/pmacct/pmacctd.conf`) | Absolute path for rendered `pmacctd` config |
| `scan_ports` | `string` | no (default `"22"`) | nmap `-p` specification for the cron port scanner (no validation; waived S1) |

**Outputs (Current):** `pmacctd_config_path`, `sqlite_db_path`, `maintenance_script_path`, `cron_file_path`, `cleanup_schedule`, `retention_hours`, `pmacctd_service_enabled`, `host_changes_applied`, `managed_files`.

**Resources (Current):** staged `local_file` resources for `pmacctd` config, SQLite schema, maintenance script, port scan script, `pmacctd` unit, cron file, host-apply script; `null_resource.preflight`, `null_resource.apply`, and `null_resource.destroy_pmacct`.

**Existing behavior:** hourly cron runs `pmacct-peer-maintenance maintain`, then `pmacct-peer-maintenance export --window 1h --output /tmp/ips.txt`, then `pmacct-port-scan`. SQLite contains `acct`, `peers` (source IPs) and `ports` (open TCP ports with `checked_at`). The port scanner writes `/tmp/ips_checked.txt`, `/tmp/ips_pending.txt`, and `/tmp/nmap.out` under lock `/tmp/pmacct-port-scan.lock`.

## Proposed Changes

### ADD: New Elements

| Element | Type | Required | Default | Description |
|---------|------|----------|---------|-------------|
| `/usr/local/sbin/pmacct-ssh-scan` | Host utility managed by new `local_file.ssh_scan_script` and installed transactionally by `host-apply.sh` | — | — | Manually launched, lock-protected SSH version/auth-method checker (`nmap --script ssh-auth-methods`) with SQLite persistence |
| `targets` | SQLite table in `sqlite_db_path` | — | — | Current SSH targets supporting password authentication: `ip TEXT NOT NULL`, `port INTEGER NOT NULL`, `version TEXT NOT NULL`, `PRIMARY KEY (ip, port)`; no `auth_methods`, no timestamp |
| `ssh_scan_script_path` | Local value; included in `local.managed_files` | — | `/usr/local/sbin/pmacct-ssh-scan` | Managed path for the new manual utility |

### MODIFY: Changed Elements

| Element | Current | New | Impact |
|---------|---------|-----|--------|
| `modules/pmacct/templates/pmacct-schema.sql.tftpl` | Creates `acct`, `peers`, `ports`, index | Adds idempotent `CREATE TABLE IF NOT EXISTS targets (...)` and preserves existing tables/data | Non-breaking, additive schema |
| `modules/pmacct/templates/host-apply.sh.tftpl` | Validates/installs/snapshots/rolls back/verifies existing scripts, schema, cron | Also stages/installs/snapshots/restores `/usr/local/sbin/pmacct-ssh-scan`, verifies `python3` and `nmap` prerequisites, and verifies the `targets` table columns/primary key; preserves existing schema and cron verification | In-place, no change to existing pmacct data or cron |
| `modules/pmacct/main.tf` | Renders existing staged files and triggers apply | Renders new script to `/var/lib/pmacct/rendered/pmacct-ssh-scan`, passes SSH scan path to host-apply, includes script in `managed_files` and apply triggers | In-place Terraform update; existing resources unchanged in identity |
| `modules/pmacct/README.md`, `.infrakit_context.md`, `.infrakit_changelog.md` | Document maintenance, export, port scanner | Document manual SSH scan utility, `targets` schema, lock/file behavior, parsing/cleanup semantics, validation | Documentation only |

### REMOVE: Deprecated Elements

| Element | Reason | Migration Path |
|---------|--------|----------------|
| None | — | — |

## Functional Requirements

### Manual execution and lock protocol

- The utility is **not scheduled by cron**; it is installed for manual root execution (`/usr/local/sbin/pmacct-ssh-scan`). Existing cron file must remain unchanged.
- Requires root and required commands (`python3`, `nmap`, `sqlite3`, standard utilities).
- Lock file `/tmp/pmacct-ssh-scan.lock` follows the previous scanner protocol:
  1. If the lock exists and its PID is active, exit immediately with code `3` without modifying files/database.
  2. If the lock exists but PID is invalid/inactive/stale, remove it.
  3. Acquire the lock atomically with no-clobber semantics, root-owned mode `0600`.
  4. Remove the lock on every normal or error exit after acquisition (cleanup trap).
  5. Reject lock symlinks/non-regular files and never overwrite an active lock.

### Target file generation

- Query SQLite `ports` for all rows where `port = 22` and write unique IP addresses to `/tmp/ips_22.txt` (one per line).
- Reject `/tmp/ips_22.txt` if it is a symlink or non-regular file; write atomically as root-owned mode `0600`.
- If no rows with `port = 22` are found, create an empty target file, skip `nmap`, leave database unchanged, release lock, exit `0`.

### Nmap invocation

- Run exactly (as root, no extra scanner flags):
  ```bash
  nmap -p22 -sV --script ssh-auth-methods --script-args="ssh.user=andrei" -iL /tmp/ips_22.txt -oX /tmp/ips_22.xml
  ```
- XML output `/tmp/ips_22.xml` must be rejected if symlink/non-regular before use (pre-created or verified root-owned mode `0600`), and nmap failure must abort without modifying the database.
- XML output is preserved after parsing for diagnostics.

### XML parsing

- Parse `/tmp/ips_22.xml` with Python 3 `xml.etree.ElementTree`.
- For each `<host>`: extract IP from its address element, port `22` element, `<service>` `product` and `version` (trimmed `product version` string; empty string if absent), and `ssh-auth-methods` script table/elem values.
- A host is **reachable/available** only if it appears in XML with `status state="up"`, has port 22 in state `open`, and has an `ssh-auth-methods` result.
- Otherwise the IP is **unavailable**.
- A host is a `targets` candidate only if its `ssh-auth-methods` list contains `password`.

### Database persistence (single transaction)

All database changes for a successful scan/parse run occur in one `BEGIN IMMEDIATE` transaction with `busy_timeout=5000`:

1. Delete **all** `targets` rows with `port = 22` (previous targets are obsolete at the start of the update).
2. For every unavailable IP, delete **all** rows for that IP from both `ports` and `targets`.
3. For every reachable host whose methods include `password`, upsert `(ip, 22, version)` into `targets` (`ON CONFLICT(ip, port) DO UPDATE SET version = excluded.version`).
4. Do not add hosts without `password` to `targets`.
5. Do not delete or modify `ports` rows for reachable hosts lacking `password`.
6. Preserve all `acct`, `peers`, and unrelated `ports`/`targets` rows.
7. If `nmap` or parsing fails, make no database changes.

- A host that was previously in `targets` but no longer supports `password` must be absent after the run (ensured by clearing port-22 targets before inserting current candidates).
- `targets` contains only current password-capable records at the end of a successful run; no timestamp or `auth_methods` column is stored.

### Logging

- Log only concise summary/error lines (for example counts of scanned hosts, targets, removed unavailable hosts, and errors); never emit IP lists or full XML to journal/stdout logs.

## Security Requirements

- No hardcoded secrets or credentials.
- All `/tmp` files (`/tmp/pmacct-ssh-scan.lock`, `/tmp/ips_22.txt`, `/tmp/ips_22.xml`, temporary SQL files) are root-owned; data files mode `0600`; symlinks/non-regular files rejected before read/write/remove; atomic creation/no-clobber where applicable.
- No modifications to existing Transmission configuration, container, traffic shaping, cron schedule, or package-owned host files.
- Host-apply preserves ownership/rollback/destroy protections for all module-managed artifacts and existing SQLite data.
- Generated host files retain metadata headers (`managed-by=terraform`, `environment=prod`, `project=torrent-performance-optimization`).
- Input `/tmp/ips_22.txt` exported from DB is validated; XML parsing uses stdlib and avoids shell interpolation of untrusted XML values when generating SQL (or validates IP/version safely).
- No new listeners, providers, or backend changes.

## Acceptance Criteria

- [ ] `pmacct-ssh-scan` utility template and staged `local_file.ssh_scan_script` exist and are installed at `/usr/local/sbin/pmacct-ssh-scan` with no cron entry added.
- [ ] Lock protocol matches prior scanner: active PID exit `3`, stale lock cleanup, atomic no-clobber root `0600` lock, guaranteed cleanup trap, symlink/non-regular rejection.
- [ ] Target extraction writes unique `ports.port = 22` IPs to `/tmp/ips_22.txt` as root-owned `0600` (empty file and clean skip when no rows).
- [ ] Nmap is invoked with the exact specified NSE command; XML output path is symlink/non-regular protected and root-owned `0600`; nmap failure leaves DB unchanged.
- [ ] XML parser extracts IP, port 22 state, SSH product/version, and `ssh-auth-methods` methods; detects unavailable hosts per agreed criteria.
- [ ] Transaction clears port-22 targets, deletes unavailable IPs from `ports` and `targets`, and upserts only password-capable hosts into `targets(ip, port, version)`; preserves other data; no timestamp/auth_methods columns.
- [ ] Schema creates `targets` idempotently and host-apply verifies its columns and primary key along with existing schema.
- [ ] Host-apply stages, snapshots, rolls back, installs, verifies, and destroys the new utility without touching cron or existing data.
- [ ] Documentation, module context, and changelog updated.
- [ ] `terraform fmt -check -recursive`, isolated `terraform validate`, rendered `bash -n`/`python` syntax checks, functional tests (lock, extraction, symlink rejection, XML parsing, DB upsert/cleanup, preserved `acct`/`peers`), and live apply verification pass.
- [ ] No breaking changes or migration required; existing module callers and host data remain compatible.

## Architecture Decision

**Selected Option**: Option C — Два файла: Bash-оркестратор + отдельный Python 3 парсер
**Rationale**: Сохраняет проверенный Bash-протокол lock/файлов/`nmap` предыдущего сканера, при этом выносит разбор XML и транзакционное обновление SQLite в отдельный Python 3 helper, который проще тестировать и валидировать независимо. Пользователь выбрал вариант C.

### Implementation Approach
- Add `templates/pmacct-ssh-scan.sh.tftpl` (Bash) rendered to `${staging_dir}/pmacct-ssh-scan` and installed at `/usr/local/sbin/pmacct-ssh-scan`:
  - root check, dependency checks (`sqlite3`, `nmap`, `python3`, standard utilities);
  - lock protocol on `/tmp/pmacct-ssh-scan.lock` (active PID exit `3`, stale/invalid removal, atomic no-clobber root `0600`, cleanup trap, symlink/non-regular rejection);
  - extract unique IPs from `ports WHERE port = 22` (sorted, validated) into `/tmp/ips_22.txt` atomically root-owned `0600`; empty result skips scan and exits `0`;
  - reject symlink/non-regular output paths, invoke exact command `nmap -p22 -sV --script ssh-auth-methods --script-args="ssh.user=andrei" -iL /tmp/ips_22.txt -oX /tmp/ips_22.xml` (XML verified root-owned `0600`), abort without DB changes on nmap failure;
  - invoke the Python parser helper with XML, target-list, and database paths; log only concise summary/error lines.
- Add `templates/pmacct-ssh-scan-parse.py.tftpl` (Python 3, stdlib only: `xml.etree.ElementTree`, `sqlite3`) rendered to `${staging_dir}/pmacct-ssh-scan-parse` and installed at `/usr/local/sbin/pmacct-ssh-scan-parse`:
  - parse XML for `<host>` address, port 22 state/service product+version, and `ssh-auth-methods` elements;
  - classify each input target IP as available only with up host + open port 22 + `ssh-auth-methods`; unavailable otherwise;
  - open SQLite with `busy_timeout=5000`, execute one `BEGIN IMMEDIATE` transaction: delete all `targets` rows with `port = 22`, delete all rows for unavailable IPs from `ports` and `targets`, upsert password-capable hosts `(ip, 22, version)` into `targets`, commit; preserve `acct`/`peers` and unrelated rows;
  - validate IP/port values before SQLite operations; print counts only, never IP lists.
- Extend `templates/pmacct-schema.sql.tftpl` with idempotent `CREATE TABLE IF NOT EXISTS targets (ip TEXT NOT NULL, port INTEGER NOT NULL, version TEXT NOT NULL, PRIMARY KEY (ip, port));` and update `host-apply.sh.tftpl` verification for `targets` columns/primary key.
- Add staged `local_file.ssh_scan_script` and `local_file.ssh_scan_parse` resources, `/usr/local/sbin/pmacct-ssh-scan` and `/usr/local/sbin/pmacct-ssh-scan-parse` local paths, apply triggers, dependencies, and `managed_files` entries; pass both paths to `host-apply.sh.tftpl`.
- Extend `host-apply.sh.tftpl` preflight (`python3`), snapshot/rollback/install/verify/destroy for both new files (ownership/executability, Python syntax check for parser); leave existing cron file content and verification unchanged; preserve existing schema/script checks and SQLite data.
- Update `README.md`, `.infrakit_context.md`, `.infrakit_changelog.md` with manual usage, lock/file/parse/DB semantics, `targets` schema, prerequisites, and validation notes.

### State Impact Details
- State operation: in-place (existing resources retain identities; new staged `local_file` resources and updated schema/apply-script hashes update triggers)
- `moved` blocks required: No
- Caller configuration changes: None; no new variables or outputs required, existing callers remain valid.

### Backward Compatibility Notes
Existing variables/outputs, cron schedule and commands, `acct`/`peers`/`ports` data, and `pmacct-port-scan` behavior remain unchanged. New `targets` table is created idempotently; the manual SSH scan utility is installed but never scheduled.
