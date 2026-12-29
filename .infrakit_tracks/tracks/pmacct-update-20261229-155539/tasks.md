# Implementation Tasks: pmacct

**Track**: `pmacct-update-20261229-155539`
**Generated**: 2026-12-29
**Source Plan**: `.infrakit_tracks/tracks/pmacct-update-20261229-155539/plan.md`

## Phase 1: `templates/pmacct-targets-select.sh.tftpl`

- [x] T1.1: Create `modules/pmacct/templates/pmacct-targets-select.sh.tftpl` with shebang, `${metadata_header}`, `set -Eeuo pipefail`, standard `PATH`, and comments describing manual usage.
- [x] T1.2: Define constants/defaults (`DB_PATH` from `sqlite_db_path`, default port `22`, default output `/tmp/targets.txt`, busy timeout `5000`) and helpers (`err`, `debug`, `die`, `usage`, `cleanup_output_tmp`, `require_cmd`, `validate_port`, `validate_output_path`, `require_readable_database`, `run_query`).
- [x] T1.3: Implement CLI parsing for `-h`/`--help`, `-v`/`--verbose`, `--port PORT`/`--port=PORT`, and `-o PATH`/`--output PATH`/`--output=PATH`; reject unknown options, missing values, and unexpected positionals with exit `2`; ensure help is side-effect-free and exits `0`.
- [x] T1.4: Implement strict port validation as decimal integer `1..65535` using base-10 arithmetic; reject empty, signed, whitespace, float, and out-of-range values.
- [x] T1.5: Implement output path validation matching export conventions: reject empty/trailing slash, symlink/dangling symlink, directory, non-regular file, missing or unwritable/unsearchable parent, and paths resolving to the SQLite database path; allow overwriting an existing regular file.
- [x] T1.6: Implement runtime prerequisite checks and database validation (exists, regular file, readable, `targets` table usable) with clear non-zero errors.
- [x] T1.7: Implement read-only query `SELECT ip FROM targets WHERE port = <validated integer>` using `sqlite3 -readonly -bail -cmd ".timeout 5000" -noheader -list`.
- [x] T1.8: Implement atomic output creation: `umask 077`, `mktemp` in destination directory, `chmod 0600`, EXIT cleanup trap, query redirect to temp, line-count validation, `mv -f` rename; empty result writes empty file with exit `0`; SQL failures leave existing output untouched.
- [x] T1.9: Print concise success status to stdout (`targets: port=<PORT> count=<N> output=<OUTPUT>`) and verbose diagnostics to stderr only, ensuring selected IP lists/DB rows are never printed.
- [x] T1.10: Verify no root check is enforced and document/verify clear permission failures for unreadable DB/unwritable output.

## Phase 2: `templates/host-apply.sh.tftpl`

- [x] T2.1: Add `TARGETS_SELECT_SCRIPT_PATH` and `STAGED_TARGETS_SELECT` path variables to the template.
- [x] T2.2: Add `require_cmd readlink` and `require_cmd wc` to preflight; verify staged `pmacct-targets-select` exists and call `check_final_path "$TARGETS_SELECT_SCRIPT_PATH" "targets select script"`.
- [x] T2.3: Add `snapshot_file targets_select "$TARGETS_SELECT_SCRIPT_PATH"` to `snapshot_setup` and corresponding restore in `rollback_apply`.
- [x] T2.4: Add `install_atomic "$STAGED_TARGETS_SELECT" "$TARGETS_SELECT_SCRIPT_PATH" 0755` to `apply_host`.
- [x] T2.5: Add module-ownership, executable (`-x`), and `bash -n` checks for `$TARGETS_SELECT_SCRIPT_PATH` in `verify_apply`.
- [x] T2.6: Include `$TARGETS_SELECT_SCRIPT_PATH` in destroy validation and module-owned removal loops while preserving SQLite data and existing artifact cleanup.

## Phase 3: `main.tf`

- [x] T3.1: Add `targets_select_script_path = "/usr/local/sbin/pmacct-targets-select"` to `locals` and include it in `local.managed_files`.
- [x] T3.2: Add `local_file.targets_select_script` with `filename = "${local.staging_dir}/pmacct-targets-select"`, `content = templatefile("${path.module}/templates/pmacct-targets-select.sh.tftpl", { metadata_header = local.metadata_header_hash, sqlite_db_path = var.sqlite_db_path })`, `file_permission = "0755"`, `directory_permission = "0755"`.
- [x] T3.3: Pass `targets_select_script_path = local.targets_select_script_path` to `local_file.host_apply_script` template arguments.
- [x] T3.4: Add `targets_select_script_path` and `targets_select_rendered = local_file.targets_select_script.content_sha256` to `local.apply_triggers`.
- [x] T3.5: Add `local_file.targets_select_script` to `depends_on` of `null_resource.preflight` and `null_resource.apply`.
- [x] T3.6: Confirm `variables.tf`, `versions.tf`, schema template, and cron template remain unchanged.

## Phase 4: `outputs.tf`

- [x] T4.1: Update only the `managed_files` output description to mention the targets-select utility; add no new outputs and leave all output values/sources unchanged.

## Phase 5: Documentation

- [x] T5.1: Update `modules/pmacct/README.md` with utility path, usage/options/defaults, examples, output safety behavior, non-root permission semantics, and host-apply lifecycle integration.
- [x] T5.2: Update `modules/pmacct/.infrakit_context.md` with the new file/template, resource, runtime path, CLI behavior, security/output rules, and managed-files entry.
- [x] T5.3: Append an implementation entry to `modules/pmacct/.infrakit_changelog.md` referencing this track and the new utility.

## Phase 6: Validation and Tests

- [x] T6.1: Run `tofu fmt -check` (or repository-standard equivalent) and isolated `tofu init -backend=false` + `tofu validate` for `modules/pmacct`.
- [x] T6.2: Render templates and verify metadata headers; run `bash -n` on rendered `pmacct-targets-select` and `host-apply.sh`.
- [x] T6.3: Run isolated functional tests with temporary SQLite DB and temp output path covering defaults, port filtering, empty results, status format, and `0600` output mode.
- [x] T6.4: Test output path safety: existing regular overwrite, symlink/dangling symlink/directory/FIFO/trailing slash, missing/unwritable parent, and output resolving to SQLite DB path rejection.
- [x] T6.5: Test CLI argument errors (`--port` invalid/out-of-range/missing, `-o`/`--output` missing, unknown options, extra positionals) exit `2` without side effects; help exits `0` without side effects; verbose stderr contains no IP list.
- [x] T6.6: Test runtime failures (missing/unreadable DB, missing `targets` table, SQLite error) exit non-zero, leave existing output untouched, clean up temp files, and do not modify DB contents.
- [x] T6.7: Test non-root execution with readable DB/writable parent succeeds and unreadable DB fails clearly.
- [x] T6.8: Verify static integration: `managed_files`, `apply_triggers`, `depends_on`, host-apply preflight/snapshot/rollback/install/verify/destroy references all include `pmacct-targets-select`.

## Phase 7: Track Registry

- [x] T7.1: Update `.infrakit_tracks/tracks.md` track status after implementation and validation are complete.
