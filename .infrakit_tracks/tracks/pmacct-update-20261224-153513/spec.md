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
| `cleanup_schedule` | `string` | no (default `15 * * * *`) | Five-field cron schedule for maintenance/export |
| `pmacctd_config_path` | `string` | no (default `/etc/pmacct/pmacctd.conf`) | Absolute path for rendered `pmacctd` config |

**Outputs (Current):** `pmacctd_config_path`, `sqlite_db_path`, `maintenance_script_path`, `cron_file_path`, `cleanup_schedule`, `retention_hours`, `pmacctd_service_enabled`, `host_changes_applied`, `managed_files`.

**Resources (Current):** staged `local_file` resources for `pmacctd` config, SQLite schema, maintenance script, `pmacctd` unit, cron file, host-apply script; `null_resource.preflight`, `null_resource.apply`, and `null_resource.destroy_pmacct`.

**Existing behavior:** hourly cron runs `pmacct-peer-maintenance maintain` then `pmacct-peer-maintenance export --window 1h --output /tmp/ips.txt`. SQLite contains `acct` and `peers`.

## Proposed Changes

### ADD: New Elements

| Element | Type | Required | Default | Description |
|---------|------|----------|---------|-------------|
| `scan_ports` | `string` variable | no | `"22"` | Port specification passed to `nmap -p`; supports nmap `-p` syntax such as `22`, `22,80,443`, `8000-8100`, `22,80-82,443`. No validation is applied; operator is responsible for valid syntax. Examples documented in script comments. |
| `/usr/local/sbin/pmacct-port-scan` | Host script managed by new `local_file.port_scan_script` and installed transactionally by `host-apply.sh` | — | — | Locked, idempotent port-scan worker invoked by cron |
| `ports` | SQLite table in `sqlite_db_path` | — | — | Stores open-port observations: `ip TEXT NOT NULL`, `port INTEGER NOT NULL`, `checked_at INTEGER NOT NULL`, `PRIMARY KEY (ip, port)` |
| `port_scan_script_path` | Local value; included in `local.managed_files` | — | `/usr/local/sbin/pmacct-port-scan` | Managed path for the new script |

### MODIFY: Changed Elements

| Element | Current | New | Impact |
|---------|---------|-----|--------|
| `modules/pmacct/templates/pmacct-peer-maintenance.cron.tftpl` | Runs `maintain` then `export --window 1h --output /tmp/ips.txt` | Same schedule, appends `/usr/local/sbin/pmacct-port-scan` as the next command in the same cron line | Non-breaking, in-place cron update |
| `modules/pmacct/templates/pmacct-schema.sql.tftpl` | Creates `acct`, `peers` and index | Adds idempotent `CREATE TABLE IF NOT EXISTS ports (...)` | Non-breaking, additive schema |
| `modules/pmacct/templates/host-apply.sh.tftpl` | Validates/installs/snapshots/rolls back/verifies existing files and schema | Also stages/installs/snapshots/restores `/usr/local/sbin/pmacct-port-scan`, verifies ownership/executability/cron command, and verifies `ports` table columns and primary key | In-place, no resource recreation of host data |
| `modules/pmacct/main.tf` | Renders existing staged files and triggers apply | Renders new script, passes `scan_ports` to script template, passes port-scan path to host-apply, includes script in `managed_files` and apply triggers | In-place Terraform update; existing resources unchanged in identity |
| `modules/pmacct/README.md`, `.infrakit_context.md`, `.infrakit_changelog.md` | Document maintenance/export only | Document scanner, lock protocol, cron behavior, `scan_ports` variable, and `ports` table | Documentation only |

### REMOVE: Deprecated Elements

| Element | Reason | Migration Path |
|---------|--------|----------------|
| None | — | — |

## Functional Requirements

### Lock protocol (`/tmp/pmacct-port-scan.lock`)

1. If the lock file exists, read its PID content and test whether that process is active.
2. If the PID process is active, exit immediately with code `3` without modifying files or lock.
3. If the lock exists but the PID is absent/invalid/inactive, remove it as stale from an abnormal prior run.
4. Create the lock atomically with the current script PID.
5. On every normal or error exit after acquiring the lock, remove the lock file.
6. A concurrent second invocation must not overwrite an active lock or run concurrently.

### File rotation semantics

1. Copy `/tmp/ips_pending.txt` to `/tmp/ips_checked.txt`, overwriting it (previous iteration IPs become excluded list).
2. If `/tmp/ips_pending.txt` is missing, create an empty `/tmp/ips_checked.txt`.
3. Copy `/tmp/ips.txt` to `/tmp/ips_pending.txt`, overwriting it (current cron export becomes new check list).
4. If `/tmp/ips.txt` is missing, exit non-zero after releasing the lock without scanning.
5. If `/tmp/ips_pending.txt` is empty or contains no IP remaining after exclusion by `/tmp/ips_checked.txt`, skip `nmap`, release the lock, and exit `0`.

### Scanning

- Invoke nmap with the required command shape, substituting configured `scan_ports`:
  ```bash
  sudo nmap -Pn -p "$SCAN_PORTS" -d -n -iL /tmp/ips_pending.txt --excludefile /tmp/ips_checked.txt -T4 -oG /tmp/nmap.out
  ```
- `sudo`, `nmap`, and required standard utilities must be present; host apply preflight verifies host prerequisites.
- Script contains comment examples of valid nmap `-p` syntax (`22`, `22,80,443`, `8000-8100`, `22,80-82,443`); it does not validate the value itself.

### Parsing and persistence

- Parse `/tmp/nmap.out` grepable output for lines matching `Host: <IP> ()  Ports: ...` and extract every `<PORT>/open/tcp/...` entry; ignore closed/filtered/non-open entries.
- Upsert each observed `(ip, port)` into `ports` in `sqlite_db_path` with `checked_at` set to the scan timestamp (Unix seconds) and update `checked_at` on conflict.
- Use one SQLite transaction for the scan results with `busy_timeout=5000`; preserve existing `acct`/`peers` data.
- Exit code `0` after successful scan/parse/persistence and lock removal even if no open ports are found.

### Cron integration

- Keep `cleanup_schedule` (default `15 * * * *`) unchanged.
- Append scanner invocation to the existing cron line after `maintain` and `export`, logging through `/usr/bin/logger -t pmacct-peer-maintenance`.
- Host apply verification requires the scanner command in the installed cron file.

## Security Requirements

- No hardcoded secrets or credentials.
- Exported/scanned files under `/tmp` created/owned by root; generated host files retain required metadata headers (`managed-by=terraform`, `environment=prod`, `project=torrent-performance-optimization`).
- Scanner `/tmp` handling must reject symlinks and non-regular files for the lock file and `/tmp/ips.txt`, `/tmp/ips_pending.txt`, `/tmp/ips_checked.txt`, and `/tmp/nmap.out`; rotations and nmap output must not follow or overwrite symlinks.
- The lock file must be created atomically/with no-clobber semantics, owned by root with mode `0600`; rotated `ips_checked.txt`/`ips_pending.txt` and `nmap.out` must be root-owned with mode `0600`.
- Scanner logging through `logger` must contain only concise status summaries/errors and must not emit the full IP list to journal logs.
- No new network listeners, provider changes, backend changes, or modifications to Transmission container/settings; scanner only initiates outbound nmap probes from the existing host cron.
- Host-apply preserves existing module ownership and rollback security checks for all managed host artifacts.

## Security Review Waivers

| Finding | Severity | Control | Waiver Justification |
|---------|----------|---------|----------------------|
| S1 | MEDIUM | SEC-INPUT | `scan_ports` validation intentionally omitted by user request; operator is responsible for valid nmap `-p` syntax. |

## Acceptance Criteria

- [ ] `scan_ports` variable with default `"22"` exists and is passed to the scanner template; no validation block is added.
- [ ] Script supports stale/active lock detection, exit code `3` on active process, atomic/no-clobber lock acquisition with `0600` root-owned lock, and guaranteed lock cleanup.
- [ ] Scanner rejects symlinks/non-regular files for lock and `/tmp` inputs/outputs, writes rotated files and `nmap.out` root-owned with mode `0600`, and logs only summary/errors without IP lists.
- [ ] Script performs pending→checked and ips→pending rotation with the accepted missing/empty handling.
- [ ] Scanner invokes nmap using configured ports, parses all open TCP ports from grepable output, and upserts `(ip, port, checked_at)` into `ports`.
- [ ] Schema creates `ports` idempotently and host-apply verifies the table/columns/primary key.
- [ ] Cron appends scanner to existing schedule/commands and host-apply verifies it.
- [ ] Host-apply stages, installs, snapshots, rolls back, destroys, and verifies the new script and updated schema/cron.
- [ ] Documentation, context, and changelog are updated.
- [ ] `terraform fmt -check -recursive`, isolated `terraform init -backend=false` / `terraform validate`, rendered `bash -n`, functional lock/scan/parser tests, and live apply verification pass.
- [ ] No breaking changes or migration required; existing `acct`/`peers` data and module callers remain compatible.

## Architecture Decision

**Selected Option**: Option A — Отдельный staged-скрипт + существующий host-apply/cron
**Rationale**: Keeps port scanning isolated from SQLite maintenance concerns while preserving the module's staged, transactional host-apply/rollback/destroy model and deterministic same-line cron ordering after maintenance/export.

### Implementation Approach
- Add `scan_ports` variable (`string`, default `"22"`, no validation) and a new `local_file.port_scan_script` rendering `templates/pmacct-port-scan.sh.tftpl` to `/var/lib/pmacct/rendered/pmacct-port-scan` with mode `0755`.
- Add `/usr/local/sbin/pmacct-port-scan` local path and include it in `local.managed_files`, apply triggers, and `host-apply.sh.tftpl` staging/snapshot/restore/install/verify/destroy flows.
- Extend `templates/pmacct-schema.sql.tftpl` with idempotent `ports` table creation and `host-apply.sh` verification of table columns and primary key.
- Append scanner invocation to the existing cron command after `maintain` and `export`, logging through `pmacct-peer-maintenance` logger.

### State Impact Details
- State operation: in-place (existing resources keep identities; rendered script/cron/schema/apply-script content hashes update triggers)
- `moved` blocks required: No
- Caller configuration changes: Optional `scan_ports` variable may be set; existing callers remain valid with default `"22"`.

### Backward Compatibility Notes
Existing module inputs/outputs and host data (`acct`, `peers`) remain compatible; `ports` is created idempotently without altering existing tables. Existing cron schedule is preserved and simply gains the scanner command after existing commands.
