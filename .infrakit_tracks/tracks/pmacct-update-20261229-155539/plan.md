# Implementation Plan: pmacct

## Summary

Extend the existing `modules/pmacct` Terraform module (Additive, in-place) with a small CLI utility `/usr/local/sbin/pmacct-targets-select`. The script queries the existing SQLite `targets` table and writes IP addresses matching a requested port to an output file, defaulting to port `22` and `/tmp/targets.txt`.

The change follows Architecture Option A: a standalone Bash script using the `sqlite3` CLI and coreutils, integrated into the module's existing `host-apply.sh` preflight/apply/rollback/verify/destroy lifecycle and `apply_triggers`. No new Terraform variables or outputs are added, no schema changes are made, and existing maintenance, port-scan, SSH-scan, cron, and SQLite behavior remain unchanged.

## Infrastructure Context

| Property | Value |
|----------|-------|
| **Track** | `pmacct-update-20261229-155539` |
| **Cloud Provider** | On-prem / bare metal (single Docker host, prod only) |
| **Module Directory** | `modules/pmacct/` |
| **Architecture Option** | Option A — Bash + `sqlite3` with existing host-apply lifecycle |
| **Change Type** | Additive |
| **Migration Required** | No |
| **State Impact** | In-place |

## Tech Stack

| Component | Version |
|-----------|---------|
| Terraform / OpenTofu | `>= 1.6, < 2.0` |
| `hashicorp/local` | `~> 2.5` |
| `hashicorp/null` | `~> 3.2` |
| Host runtime | Bash, `sqlite3` CLI, GNU coreutils (`mktemp`, `chmod`, `mv`, `rm`, `readlink`, `dirname`, `basename`, `wc`, `tr`) |

## File Structure

```text
modules/pmacct/
├── main.tf                                      # add staged targets-select local_file, path local, managed_files/trigger/depends_on integration
├── variables.tf                                 # unchanged (no new variables)
├── outputs.tf                                   # unchanged outputs; update managed_files description only
├── versions.tf                                  # unchanged provider/version constraints
├── README.md                                    # document targets-select utility, CLI, defaults, output safety, examples
├── .infrakit_context.md                         # add utility path/behavior and resource/lifecycle documentation
├── .infrakit_changelog.md                       # append implementation entry for this track
└── templates/
    ├── pmacctd.conf.tftpl                       # unchanged
    ├── pmacct-schema.sql.tftpl                  # unchanged (targets table already exists)
    ├── pmacct-peer-maintenance.sh.tftpl         # unchanged
    ├── pmacct-port-scan.sh.tftpl                # unchanged
    ├── pmacct-ssh-scan.sh.tftpl                 # unchanged
    ├── pmacct-ssh-scan-parse.py.tftpl           # unchanged
    ├── pmacct-peer-maintenance.cron.tftpl       # unchanged (no cron entry for new utility)
    ├── pmacctd.service.tftpl                    # unchanged
    ├── pmacct-targets-select.sh.tftpl           # NEW: Bash CLI querying targets and atomically writing selected IPs
    └── host-apply.sh.tftpl                      # extend preflight/snapshot/apply/verify/rollback/destroy for new script
```

## Input Variables Design

### New Variables

None. The utility path, default port, and default output path are fixed by the spec.

### Existing Variables (Unchanged)

| Variable | Type | Required | Default | Mapping |
|----------|------|----------|---------|---------|
| `interface` | `string` | no | `enp4s0` | Unchanged |
| `peer_port` | `number` | no | `51414` | Unchanged |
| `sqlite_db_path` | `string` | no | `/var/lib/pmacct/peers.db` | Passed to `local_file.targets_select_script` template as `DB_PATH` |
| `retention_hours` | `number` | no | `168` | Unchanged |
| `cleanup_schedule` | `string` | no | `15 * * * *` | Unchanged |
| `pmacctd_config_path` | `string` | no | `/etc/pmacct/pmacctd.conf` | Unchanged |
| `scan_ports` | `string` | no | `22` | Unchanged; port scanner only |

### Variable-to-Resource Mapping

| Variable | Resource / Destination | Argument / Use |
|----------|------------------------|----------------|
| `var.sqlite_db_path` | `local_file.targets_select_script` | `templatefile(..., { metadata_header = local.metadata_header_hash, sqlite_db_path = var.sqlite_db_path })` |
| `local.targets_select_script_path` | `local_file.host_apply_script` | Passed to template for preflight/snapshot/apply/verify/rollback/destroy path handling |

## Resources to Provision

No new Terraform resource types or providers are introduced. Existing provider/resource arguments remain consistent with current module usage.

### New Terraform Resources

| # | Resource Type | Name | Arguments | Purpose |
|---|---------------|------|-----------|---------|
| 1 | `local_file` | `targets_select_script` | `filename = "${local.staging_dir}/pmacct-targets-select"`, `content = templatefile("${path.module}/templates/pmacct-targets-select.sh.tftpl", { metadata_header = local.metadata_header_hash, sqlite_db_path = var.sqlite_db_path })`, `file_permission = "0755"`, `directory_permission = "0755"` | Stage the targets-selection CLI script |

### Modified Terraform Resources / Locals

| # | Element | Change | Purpose |
|---|---------|--------|---------|
| 1 | `locals` in `main.tf` | Add `targets_select_script_path = "/usr/local/sbin/pmacct-targets-select"`; add it to `managed_files` | Track the new managed host path |
| 2 | `local_file.host_apply_script` | Pass `targets_select_script_path` to the host-apply template | Install/verify/rollback/destroy the new script |
| 3 | `locals.apply_triggers` | Add `targets_select_script_path` and `targets_select_rendered = local_file.targets_select_script.content_sha256` | Re-run preflight/apply when the script content or path changes |
| 4 | `null_resource.preflight` and `null_resource.apply` | Add `local_file.targets_select_script` to `depends_on` | Ensure the staged script exists before host-apply runs |
| 5 | `null_resource.destroy_pmacct` | Keep existing `depends_on`; destroy behavior extended in `host-apply.sh` | Preserve destroy-time cleanup ordering |
| 6 | `outputs.tf` `managed_files` description | Mention the targets-select utility alongside existing managed files | Keep human-facing output documentation accurate without adding outputs |

No changes to `variables.tf`, `versions.tf`, SQLite schema, or `templates/pmacct-peer-maintenance.cron.tftpl`.

### Host Artifacts

| Artifact | Action | Details |
|----------|--------|---------|
| `/var/lib/pmacct/rendered/pmacct-targets-select` | New staged file | Mode `0755`, metadata header comments, rendered from Bash template |
| `/usr/local/sbin/pmacct-targets-select` | New installed utility | Root-owned, executable, module metadata header; manual invocation only |
| `/tmp/targets.txt` (default runtime output) | Runtime-created output file | Created/replaced by the utility with mode `0600`; not module-managed at destroy time |
| `/var/lib/pmacct/peers.db` | Unchanged | Utility opens SQLite read-only; no schema or data changes |
| `/etc/cron.d/pmacct-peer-maintenance` | Unchanged | Utility is not scheduled |

## Detailed Design

### Bash Utility (`templates/pmacct-targets-select.sh.tftpl`)

- Header and safety:
  - Shebang `#!/usr/bin/env bash`, `${metadata_header}`, descriptive comments, `set -Eeuo pipefail`, and standard `PATH` consistent with other module scripts.
  - `DB_PATH="${sqlite_db_path}"` (Terraform template interpolation; escape Bash literal expansions as `$${...}` per existing templates).
  - Constant defaults: `DEFAULT_PORT=22`, `DEFAULT_OUTPUT="/tmp/targets.txt"`, `SQLITE_BUSY_TIMEOUT_MS=5000`.
  - `VERBOSE=false`, `OUTPUT_TMP_FILE=""`.
  - Helpers: `err`, `debug`, `die`, `usage`, `cleanup_output_tmp`, `require_cmd`, `validate_port`, `validate_output_path`, `require_readable_database`, `run_query`.
  - No root check: any user with read access to the SQLite database and write access to the chosen output directory may run it.
- CLI parsing:
  - Usage: `pmacct-targets-select [--port PORT] [-o PATH|--output PATH] [-v|--verbose] [-h|--help]`.
  - Defaults: port `22`, output `/tmp/targets.txt`.
  - Accepted options: `-h`/`--help`, `-v`/`--verbose`, `--port PORT` (optionally `--port=PORT`), `-o PATH`/`--output PATH` (optionally `--output=PATH`).
  - `-h`/`--help` prints usage/examples and exits `0` without validating the database, creating temp files, or writing output.
  - Unknown options, missing option values, malformed/empty values, or unexpected positional arguments print an error and exit `2`; no DB/output side effects.
  - Port validation: require decimal digits only, numeric value integer in `1..65535`; reject empty, signs, whitespace, floats, or out-of-range values (exit `2`). Use base-10 arithmetic to avoid leading-zero octal issues.
  - Output validation failure is a clear runtime error (non-zero exit); missing/empty option value remains exit `2`.
- Output path validation (mirrors `pmacct-peer-maintenance export` conventions):
  - Reject empty path and trailing `/` (directory).
  - Reject existing symlink (`[ -L ]`, including dangling links), directory, or non-regular file (e.g., FIFO/socket/device); allow overwriting an existing regular file.
  - Require parent directory to exist, be a directory, and be writable/searchable (`-w` and `-x`); reject unwritable/missing parent with clear error.
  - Resolve database and output paths with `readlink -f` and reject an output path that resolves to the SQLite database path (including via a symlinked directory). Construct `output_real` safely when the resolved directory is `/`.
  - Re-check output path after creating temp file only if needed by implementation; `mv -f` atomically replaces the destination directory entry and does not follow a final symlink.
- Runtime prerequisite and DB validation:
  - Check required commands (`sqlite3`, `mktemp`, `chmod`, `mv`, `rm`, `readlink`, `dirname`, `basename`, `wc`, `tr`) with concise error on missing command.
  - Validate `DB_PATH` exists, is a regular file, and is readable; fail clearly otherwise.
  - Verify `targets` table exists/usable via a read-only SQLite query; handle missing table/corrupt/non-SQLite DB with a clear error and non-zero exit.
- SQLite query and atomic output:
  - Use `sqlite3 -readonly -bail -cmd ".timeout $SQLITE_BUSY_TIMEOUT_MS" -noheader -list "$DB_PATH" "SELECT ip FROM targets WHERE port = $PORT;"` (port is strictly validated decimal integer, so safe to embed; `-readonly` guarantees no writes). No `ORDER BY` is required.
  - Create temp file in the output destination directory with `mktemp` (under `umask 077`), `chmod 0600`, and install an EXIT trap cleaning the temp file until successful rename.
  - Redirect query output to the temp file. On SQLite failure, do not rename; remove temp, leave any existing output untouched, and exit non-zero with a concise error (no IP lists/DB contents).
  - Count lines from temp (`wc -l` with validation), then `mv -f -- "$OUTPUT_TMP_FILE" "$OUTPUT"` and clear the temp variable/trap.
  - Empty result produces an empty temp file, renames it into place, prints count `0`, and exits `0`.
  - On success print exactly one concise status line to stdout: `targets: port=<PORT> count=<N> output=<OUTPUT>`.
  - `-v`/`--verbose` writes stage/path/query/count diagnostics to stderr only; never print selected IPs, SQL result content, or DB rows.

### `templates/host-apply.sh.tftpl` Changes

- Add path constants:
  - `TARGETS_SELECT_SCRIPT_PATH="${targets_select_script_path}"`
  - `STAGED_TARGETS_SELECT="$STAGING_DIR/pmacct-targets-select"`
- Preflight:
  - Add `require_cmd readlink` and `require_cmd wc` for the new utility's runtime dependencies (existing checks already cover `sqlite3`, `mktemp`, `chmod`, `mv`, `tr`, etc.).
  - Require staged `pmacct-targets-select` file exists.
  - Add `check_final_path "$TARGETS_SELECT_SCRIPT_PATH" "targets select script"` to reject symlink/non-regular/unowned existing files.
  - Leave existing config/schema/scripts/cron/unit/DB/interface checks unchanged.
- Snapshot and rollback:
  - Add `snapshot_file targets_select "$TARGETS_SELECT_SCRIPT_PATH"` in `snapshot_setup`.
  - Add `restore_snapshot_file targets_select "$TARGETS_SELECT_SCRIPT_PATH" || true` in `rollback_apply`.
- Apply:
  - Add `install_atomic "$STAGED_TARGETS_SELECT" "$TARGETS_SELECT_SCRIPT_PATH" 0755`.
  - Keep existing SQLite schema operation and service stop/restart order unchanged.
- Verify:
  - Add `file_is_module_owned "$TARGETS_SELECT_SCRIPT_PATH"` check.
  - Add executable check (`-x`).
  - Add `bash -n "$TARGETS_SELECT_SCRIPT_PATH"` syntax check.
  - Leave existing ownership, syntax, cron, schema, and SQLite health checks intact.
- Destroy:
  - Include `$TARGETS_SELECT_SCRIPT_PATH` in the symlink/non-regular/module-owned validation loop and module-owned removal loop; preserve SQLite database and existing cleanup behavior.

## Output Values Design

No new outputs are added. Existing outputs remain compatible:

| Output | Source | Description |
|--------|--------|-------------|
| `pmacctd_config_path` | `var.pmacctd_config_path` | Unchanged |
| `sqlite_db_path` | `var.sqlite_db_path` | Unchanged |
| `maintenance_script_path` | `local.maintenance_script_path` | Unchanged |
| `cron_file_path` | `local.cron_file_path` | Unchanged |
| `cleanup_schedule` | runtime state with variable fallback | Unchanged |
| `retention_hours` | runtime state with variable fallback | Unchanged |
| `pmacctd_service_enabled` | runtime state fallback `false` | Unchanged |
| `host_changes_applied` | runtime state fallback `false` | Unchanged |
| `managed_files` | `local.managed_files` | Existing list now includes `/usr/local/sbin/pmacct-targets-select`; description updated accordingly |

## Tagging Strategy

`local_file` and `null_resource` do not support cloud tags. Every generated host artifact must include the project `local.required_metadata` header comments in deterministic sorted order:

```text
# environment=prod
# managed-by=terraform
# project=torrent-performance-optimization
```

The new Bash script receives `local.metadata_header_hash` through `templatefile`. No other tagging mechanism applies to this on-prem host module.

## Implementation Phases

1. **`templates/pmacct-targets-select.sh.tftpl`** — Implement the standalone Bash CLI: argument parsing/defaults/exit `2`, side-effect-free help, verbose stderr diagnostics, read-only SQLite query, strict output-path safety, atomic `0600` temp-file replacement, zero-match empty output, concise status line.
2. **`templates/host-apply.sh.tftpl`** — Add the new script path/staged path, preflight prerequisite and ownership checks, snapshot/rollback coverage, atomic install, verify ownership/executability/`bash -n`, and destroy cleanup while preserving existing artifacts and SQLite data.
3. **`main.tf`** — Add `targets_select_script_path`, add it to `managed_files`, add `local_file.targets_select_script`, pass the path to `host_apply_script`, and extend `apply_triggers` and `depends_on`.
4. **`outputs.tf`** — Update only the `managed_files` description to mention the new utility; do not add outputs.
5. **Documentation** — Update `modules/pmacct/README.md` and `modules/pmacct/.infrakit_context.md` with the new utility, path, CLI/defaults, output safety behavior, non-root semantics, and lifecycle integration; append an implementation entry to `modules/pmacct/.infrakit_changelog.md`.
6. **Validation and tests** — Run formatting/validation checks, rendered syntax checks, and isolated functional tests for CLI behavior, SQLite reads, output safety, permissions, and no data modification; verify host-apply static integration and (where available in the existing deployment workflow) apply/preflight behavior.
7. **Track registry** — Update `.infrakit_tracks/tracks.md` status after implementation/verification.

## Constraints from coding-style.md

- Keep resources in `main.tf`, variables in `variables.tf`, outputs in `outputs.tf`, and version constraints in `versions.tf`; do not add provider/backend blocks to the module.
- Use `snake_case` Terraform identifiers and kebab-case host artifact name `/usr/local/sbin/pmacct-targets-select`.
- Preserve pessimistic provider constraints (`~>`); introduce no new providers or resources beyond `local_file`.
- Include metadata headers in every generated host file/script.
- Never hardcode secrets, credentials, or API keys.
- No root requirement in the utility; validate database and output permissions explicitly with clear failures.
- Never modify SQLite data: use read-only SQLite access and do not touch existing `acct`/`peers`/`ports`/`targets` rows.
- Reject symlink/non-regular output files and database-path alias outputs; write atomically with mode `0600`.
- Do not add network exposure/listeners or automatic scheduling.
- Preserve existing host-apply ownership checks, rollback/destroy safety, and all existing module behavior.
- Beware Terraform template interpolation in Bash scripts: escape Bash parameter expansions as `$${...}` where existing templates do.

## Notes

### Known Challenges

- `targets` may have no rows for a port, valid and empty — must still atomically write an empty file with count `0` and exit `0`.
- Output paths may be relative, symlinked parents, or existing regular files; path resolution must correctly compare against the SQLite database real path and reject symlink destination files without rejecting legitimate regular-file overwrite.
- Temp files must be in the destination directory for atomic rename on the same filesystem, created with restrictive permissions (`0600`, `umask 077`), and cleaned up on all failure paths without disturbing an existing output file.
- SQLite errors (missing DB, unreadable DB, missing `targets` table, corrupt file, busy lock) must produce clear non-zero failures and must not expose database rows or leave partial output.
- Because the module installs the SQLite DB as root-owned mode `0600`, non-root invocation is allowed by the script but will fail with a permission error unless the caller has read access; this matches the spec's "no root check" requirement and must be documented clearly.
- `-h`/`--help` must remain side-effect-free even if the database is unavailable or output path is invalid; argument errors must consistently exit `2`.
- Host-apply verification must not assume the utility is root-only and must only install/verify its ownership, executable mode, and Bash syntax.

### Design Decisions

- Use a standalone Bash script and existing `sqlite3` CLI (Option A), matching all existing pmacct utilities and avoiding new runtime dependencies.
- Use `sqlite3 -readonly` plus a strictly validated integer port; no SQL string from user input reaches SQLite.
- Use `mktemp` in the output directory + `mv -f` for atomic replacement, following the existing `export` convention but with destination symlink/non-regular rejection.
- Expose the path through `managed_files` only; no new Terraform variables or outputs.
- Integrate the script into every existing host-apply lifecycle phase and trigger hash so rollback/destroy behavior remains consistent with the other managed scripts.

## Acceptance Tests

- `tofu fmt -check` (or repository-standard equivalent) passes; isolated `tofu init -backend=false` + `tofu validate` passes for `modules/pmacct`.
- Render templates and verify metadata headers; `bash -n` passes for rendered `pmacct-targets-select` and `host-apply.sh`.
- Isolated functional tests with a temporary SQLite database and temporary output paths:
  - default invocation selects only `targets` rows for port `22`, writes one IP per line to `/tmp/targets.txt` when using defaults against test paths, prints `targets: port=22 count=N output=/tmp/targets.txt`, and sets output mode `0600`;
  - `--port <PORT>` filters to matching port; no matching rows writes an empty output file and exits `0` with `count=0`;
  - existing regular output file is atomically overwritten; symlink/dangling symlink/directory/FIFO/non-regular output, trailing slash, missing/unwritable parent, and output resolving to the SQLite database path are rejected;
  - invalid port (`0`, `65536`, `abc`, `22.5`, negatives, whitespace, empty), unknown options, missing values for `--port`/`-o`/`--output`, and unexpected positional arguments exit `2` without side effects;
  - `-h`/`--help` exits `0` with no DB/output changes; `-v`/`--verbose` writes diagnostics to stderr and never prints selected IPs;
  - missing/unreadable DB, missing `targets` table, and SQLite query failure exit non-zero with concise errors, leave any existing output untouched, and clean up temp files;
  - running as a non-root user with a readable test DB and writable parent succeeds; unreadable DB fails clearly;
  - database file is not modified (checksum/content unchanged) after successful and failed invocations.
- Static host-apply checks confirm staged path, preflight check, snapshot, rollback, atomic install, ownership/executable/`bash -n` verify, destroy removal, `managed_files`, `apply_triggers`, and `depends_on` include the new script.
