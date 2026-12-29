# Update Specification: pmacct

## Change Overview

| Property | Value |
|----------|-------|
| **Change Type** | Additive |
| **Migration Required** | No |
| **State Impact** | In-place |

## Existing Module (Current State)

**Module Directory**: `modules/pmacct/`
**Provider**: `hashicorp/local ~> 2.5`, `hashicorp/null ~> 3.2` (on-prem / bare-metal host; no cloud provider)
**Terraform Version**: `>= 1.6, < 2.0`

**Variables (Current):**

| Variable | Type | Required | Description |
|----------|------|----------|-------------|
| `interface` | `string` | no (`enp4s0`) | Network interface monitored by `pmacctd` |
| `peer_port` | `number` | no (`51414`) | Destination TCP port in the SYN BPF filter |
| `sqlite_db_path` | `string` | no (`/var/lib/pmacct/peers.db`) | Local SQLite database path |
| `retention_hours` | `number` | no (`168`) | Hours to retain peer rows before cleanup |
| `cleanup_schedule` | `string` | no (`15 * * * *`) | Five-field cron schedule for maintenance/export/port scan |
| `pmacctd_config_path` | `string` | no (`/etc/pmacct/pmacctd.conf`) | Rendered `pmacctd` configuration path |
| `scan_ports` | `string` | no (`22`) | nmap `-p` port specification for the cron port scanner |

**Outputs (Current):** `pmacctd_config_path`, `sqlite_db_path`, `maintenance_script_path`, `cron_file_path`, `cleanup_schedule`, `retention_hours`, `pmacctd_service_enabled`, `host_changes_applied`, `managed_files`.

**Existing SQLite `targets` table:** `ip TEXT NOT NULL`, `port INTEGER NOT NULL`, `version TEXT NOT NULL`, `PRIMARY KEY (ip, port)`. It stores current password-capable SSH hosts, currently populated on port `22`.

## Proposed Changes

### ADD: New Elements

| Element | Type | Required | Default | Description |
|---------|------|----------|---------|-------------|
| `/usr/local/sbin/pmacct-targets-select` | Terraform-managed CLI script | N/A | Installed at fixed module path | Small utility that reads SQLite `targets` and writes IPs matching a requested port to an output file |
| `--port PORT` | CLI option | no | `22` | Integer TCP/UDP port number `1..65535`; non-integer, out-of-range, missing value, and malformed values are rejected with a clear error and non-zero exit |
| `-o PATH` / `--output PATH` | CLI option | no | `/tmp/targets.txt` | Destination file for selected IPs |
| `-h` / `--help` | CLI option | no | N/A | Side-effect-free usage, examples, allowed arguments, and defaults |
| `-v` / `--verbose` | CLI option | no | `false` | Opt-in diagnostic messages to stderr; must not print selected IP lists or secrets |

### Script Behavior

- Queries the configured SQLite database (`sqlite_db_path`) table `targets` for rows matching the requested `port` and selects the `ip` values. One IP per line in the output file; no ordering guarantee is required.
- Since `(ip, port)` is the table primary key, matching IPs are unique for a given port.
- If no rows match, writes an empty output file and exits `0`.
- On success, writes a concise status line to stdout, for example: `targets: port=22 count=N output=/tmp/targets.txt`. Verbose diagnostics go to stderr and must not expose the IP list.
- Does not require root. If the database, table, or SQLite operation is unavailable/unreadable, exits non-zero with a clear error message.
- Unknown options, missing option values, invalid port values, and unexpected positional arguments exit with code `2`.
- Output file handling follows existing `pmacct-peer-maintenance export` conventions:
  - reject symlink targets, directories, and non-regular files;
  - reject missing or unwritable parent directories;
  - reject an output path resolving to the SQLite database path;
  - write atomically using a temporary file in the destination directory and rename into place;
  - create final/temporary files with mode `0600`;
  - allow overwriting an existing regular file;
  - if no matches exist, still write/atomically replace the output with an empty file and exit `0`.

### Terraform and Host Integration

- Add a new rendered `local_file` resource for the script, sourced from a new `.tftpl` template in `modules/pmacct/templates/`.
- Add the script path to `local.managed_files`; do **not** add a new Terraform output.
- Include the rendered script hash in `local.apply_triggers` so changes cause preflight/apply replacement.
- Integrate the script into the existing `host-apply.sh` orchestrator lifecycle: preflight checks staged/final path ownership and prerequisites, apply snapshots/installs/verifies the script (ownership, mode, syntax), rollback restores the prior file, and destroy removes the module-owned script.
- Add any required shell prerequisite checks consistent with existing pmacct scripts (for example `sqlite3` and coreutils already required by the module).
- Preserve `acct`, `peers`, `ports`, and `targets` data; the script is read-only against SQLite.

### MODIFY: Changed Elements

| Element | Current | New | Impact |
|---------|---------|-----|--------|
| `modules/pmacct/main.tf` | Manages existing pmacct scripts | Adds staged `local_file` for `pmacct-targets-select` and managed-files/triggers/lifecycle integration | Non-breaking, in-place update |
| `modules/pmacct/templates/host-apply.sh.tftpl` | Installs/verifies existing module files | Also snapshots/installs/verifies/removes `pmacct-targets-select` | Non-breaking, in-place update |
| `modules/pmacct/README.md`, `.infrakit_context.md`, `.infrakit_changelog.md` | Document existing utilities | Document the new targets-selection utility and update track history | Non-breaking |

### REMOVE: Deprecated Elements

| Element | Reason | Migration Path |
|---------|--------|----------------|
| None | N/A | N/A |

## Security Requirements

- No hardcoded secrets, credentials, or IP addresses.
- Script output directory/file validation rejects symlinks and non-regular files; output files use mode `0600` and atomic replacement.
- Reject output paths that resolve to the SQLite database path to prevent accidental database overwrite.
- Port input is strictly validated as an integer in `1..65535`; parameterized SQLite usage or equivalent safe handling prevents SQL injection.
- Verbose diagnostics and status lines must not emit IP lists or database contents.
- The utility only reads `targets`; it never modifies or deletes SQLite rows.
- No root requirement; failures due to permissions must be explicit and non-zero.

## Acceptance Criteria

- [ ] New script `/usr/local/sbin/pmacct-targets-select` is rendered by Terraform from a template and included in `managed_files`.
- [ ] `--port PORT` defaults to `22`, accepts only integers `1..65535`, and rejects invalid values.
- [ ] `-o PATH` / `--output PATH` defaults to `/tmp/targets.txt` and writes one matching IP per line without requiring sorting.
- [ ] `-h`/`--help` is side-effect-free; `-v`/`--verbose` writes diagnostics to stderr without IP lists; bad arguments exit `2`.
- [ ] Empty match writes an empty output file and exits `0`.
- [ ] Output file handling rejects symlinks/directories/missing-or-unwritable parent/DB path, writes atomically with mode `0600`, and overwrites regular files.
- [ ] Database/table/SQLite errors produce a clear non-zero failure.
- [ ] Successful run prints a concise status line to stdout.
- [ ] Host-apply preflight/apply/rollback/destroy and apply triggers include the new script.
- [ ] No new variables or outputs; existing `acct`/`peers`/`ports`/`targets` data and behavior are preserved.
- [ ] `tofu fmt -check` and `tofu validate` pass; rendered script passes `bash -n`.

## Out of Scope

- No changes to the `targets` schema or scan behavior.
- No changes to `pmacct-ssh-scan` / `pmacct-ssh-scan-parse` or port scanner logic.
- No automatic scheduling/cron execution of the new script.
- No new Terraform variables or outputs.
- No sorting guarantee for output IPs.

## Architecture Decision

**Selected Option**: Option A — Bash + `sqlite3` with existing host-apply lifecycle
**Rationale**: Preserves the module's established pattern for host utilities, requires no new runtime dependency beyond the already-required `sqlite3` CLI, and keeps transactional installation, verification, rollback, and destroy behavior consistent with the existing pmacct scripts.

### Implementation Approach

- Add `modules/pmacct/templates/pmacct-targets-select.sh.tftpl` using Bash, `sqlite3`, and standard coreutils.
- Render the script to `/var/lib/pmacct/rendered/pmacct-targets-select` with a new `local_file` resource and mode `0755`.
- Add `/usr/local/sbin/pmacct-targets-select` to `local.managed_files`.
- Include the rendered script's hash/content trigger in `local.apply_triggers`.
- Extend `modules/pmacct/templates/host-apply.sh.tftpl` to:
  - require `sqlite3` and include the new staged/final paths in preflight;
  - snapshot the existing final file before apply;
  - install the staged script atomically;
  - verify module ownership, executable mode, and `bash -n` syntax;
  - restore the snapshot on rollback;
  - remove the module-owned script on destroy.
- Implement CLI parsing for `-h`/`--help`, `-v`/`--verbose`, `--port` (default `22`), and `-o`/`--output` (default `/tmp/targets.txt`).
- Strictly validate the port as an integer in `1..65535` before querying SQLite; use a read-only SQLite query against `targets`.
- Validate the output path and parent directory, reject symlinks/non-regular files and the SQLite database path, and write atomically via a temporary file in the destination directory with mode `0600`, replacing regular files as specified.
- Write one matching IP per line (no ordering guarantee), create an empty file on no matches, and print the concise success status line to stdout.
- Ensure all error messages and non-zero exits are clear; unknown options and malformed arguments exit `2`.
- Update `modules/pmacct/README.md`, `.infrakit_context.md`, and `.infrakit_changelog.md` to document the utility and track changes.

### State Impact Details

- State operation: in-place update.
- `moved` blocks required: No.
- Caller configuration changes: None. No new variables or outputs are added.

### Backward Compatibility Notes

- Existing module resources, managed files, cron behavior, and SQLite schema/data are unaffected.
- Existing deployments will render and install the additional script during the next module apply.
- Existing callers do not need configuration changes.
