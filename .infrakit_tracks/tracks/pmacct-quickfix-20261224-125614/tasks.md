# Implementation Tasks: pmacct quick fix

**Track**: `pmacct-quickfix-20261224-125614`
**Generated**: 2026-12-24
**Source Plan**: `.infrakit_tracks/tracks/pmacct-quickfix-20261224-125614/plan.md`

## Phase 1: Maintenance script template
- [x] T1.1: Add `export --window <1h|1d|1w|N> --output <path>` to script usage text
- [x] T1.2: Implement `export` argument parsing (`--window`, `--window=`, `--output`, `--output=`) with clear errors and exit code 2 for invalid usage
- [x] T1.3: Implement output path validation (non-empty, not trailing slash, not directory or symlink, existing writable/executable parent, not SQLite DB path including resolved path)
- [x] T1.4: Implement rolling-window IP query sorted by IP and atomic write via temp file in destination directory, `chmod 0600`, `mv`, with temp cleanup on failure
- [x] T1.5: Print concise export summary without listing IPs; preserve `maintain` and `count` behavior

## Phase 2: Documentation and artifacts
- [x] T2.1: Update `modules/pmacct/README.md` with `export` usage, output format, permissions, atomic write, and examples
- [x] T2.2: Update `modules/pmacct/.infrakit_context.md` maintenance CLI contract with `export`
- [x] T2.3: Append the `pmacct-quickfix-20261224-125614` entry to `modules/pmacct/.infrakit_changelog.md`

## Phase 3: Validation
- [x] T3.1: Run `terraform fmt -check -recursive` and isolated `terraform init -backend=false` / `terraform validate`
- [x] T3.2: Render templates and run `bash -n` on rendered maintenance and host-apply scripts
- [x] T3.3: Run temp SQLite tests for export: 1h/1d/1w windows, sorted one-IP-per-line unique output, empty result, invalid args/path errors, DB-path collision, locked DB failure preserving existing target, and `0600` permissions
- [x] T3.4: Re-apply updated script to live host, verify service remains active and live export matches `count --window 1h` with valid plain text
- [x] T3.5: Mark all tasks complete, update track status to `✅ done`, and report validation results
