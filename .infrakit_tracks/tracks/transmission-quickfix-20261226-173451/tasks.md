# Implementation Tasks: transmission

**Track**: `transmission-quickfix-20261226-173451`
**Generated**: 2026-12-26
**Source Plan**: `.infrakit_tracks/tracks/transmission-quickfix-20261226-173451/plan.md`

## Phase 1: Script templates

- [x] T1.1: Update `modules/transmission/templates/net-apply.sh.tftpl` — add `-v`/`--verbose` stderr debug logging across root/interface/ethtool/tc/shaping/verification stages, `-h`/`--help` with purpose/parameters/examples/journal capture before privilege checks, unknown-argument exit `2`, preserving existing behavior and error messages
- [x] T1.2: Update `modules/transmission/templates/host-apply.sh.tftpl` — add `-v`/`--verbose` and `-h`/`--help` argument parsing around `preflight|apply|rollback|destroy`, stderr debug logs for preflight/snapshot/install/verify/cleanup/rollback/error/destroy stages, expanded help with allowed commands and examples, unknown/missing/extra arguments exit `2`

## Phase 2: Documentation and artifacts

- [x] T2.1: Update `modules/transmission/README.md` — document `-v`/`--verbose`, `-h`/`--help`, allowed commands/parameters, examples, and journal logging for `torrent-net-apply` and `torrent-host-apply.sh`
- [x] T2.2: Update `modules/transmission/.infrakit_context.md` — record verbose diagnostics and help behavior for both generated scripts
- [x] T2.3: Append quick-fix entry to `modules/transmission/.infrakit_changelog.md` for track `transmission-quickfix-20261226-173451`

## Phase 3: Validation, deployment, and completion

- [x] T3.1: Run `tofu -chdir=modules/transmission fmt -check`, isolated `init -backend=false`, and `validate` (or `terraform` with offline mirror if OpenTofu cannot resolve providers; report clearly)
- [x] T3.2: Render updated templates and verify `bash -n` syntax, metadata headers, paths, and permissions
- [x] T3.3: Smoke-test `--help`/`-h`, unknown/missing/extra arguments, `-v`/`--verbose` stderr diagnostics, default non-verbose output, and journal capture; use read-only/isolated checks where live network mutation is avoidable
- [x] T3.4: Apply updated module live, verify staged/installed scripts expose the new CLI, verify `torrent-net-apply.service` remains active/enabled, and verify `host-apply.sh preflight -v` succeeds without host changes
- [x] T3.5: Update `.infrakit_tracks/tracks.md` status for `transmission-quickfix-20261226-173451` to `✅ done` only after validation and verification pass
