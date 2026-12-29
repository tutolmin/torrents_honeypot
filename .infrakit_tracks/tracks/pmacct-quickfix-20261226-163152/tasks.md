# Implementation Tasks: pmacct

**Track**: `pmacct-quickfix-20261226-163152`
**Generated**: 2026-12-26
**Source Plan**: `.infrakit_tracks/tracks/pmacct-quickfix-20261226-163152/plan.md`

## Phase 1: Script templates

- [x] T1.1: Update `modules/pmacct/templates/pmacct-peer-maintenance.sh.tftpl` — add `-v`/`--verbose` parsing (before/after subcommand), stderr debug logging, expanded `-h`/`--help` usage with commands, valid parameters/ranges, and examples; preserve existing CLI behavior and JSON output
- [x] T1.2: Update `modules/pmacct/templates/pmacct-port-scan.sh.tftpl` — add `-v`/`--verbose` and `-h`/`--help` argument parsing, stderr debug logging for lock/rotation/scan/SQLite stages, unknown-argument error handling, and detailed help/examples
- [x] T1.3: Update `modules/pmacct/templates/pmacct-ssh-scan.sh.tftpl` — add `-v`/`--verbose` and `-h`/`--help` argument parsing, stderr debug logging for lock/extraction/scan/parser stages, unknown-argument error handling, and detailed help/examples
- [x] T1.4: Update `modules/pmacct/templates/pmacct-ssh-scan-parse.py.tftpl` — add `-v`/`--verbose`, detailed argparse description/epilog examples, stderr debug logging for target/XML/SQLite stages, and preserve default summary output
- [x] T1.5: Update `modules/pmacct/templates/host-apply.sh.tftpl` — add `-v`/`--verbose` and `-h`/`--help` handling for `preflight|apply|destroy`, stderr debug logging for apply/rollback/verify/destroy stages, unknown-argument errors, and detailed help/examples

## Phase 2: Documentation and artifacts

- [x] T2.1: Update `modules/pmacct/README.md` — document `-v`/`--verbose` and `--help` for all scripts, journal/logging examples, and valid launch parameters
- [x] T2.2: Update `modules/pmacct/.infrakit_context.md` — record verbose logging and help behavior for the generated scripts
- [x] T2.3: Append quick-fix entry to `modules/pmacct/.infrakit_changelog.md` for track `pmacct-quickfix-20261226-163152`

## Phase 3: Validation, deployment, and completion

- [x] T3.1: Run `tofu -chdir=modules/pmacct fmt -check`, isolated `tofu -chdir=modules/pmacct init -backend=false`, and `tofu -chdir=modules/pmacct validate` (or `terraform` with offline mirror if needed)
- [x] T3.2: Render updated templates and verify `bash -n` syntax for the four shell scripts, Python AST/syntax for the parser, metadata headers on every generated file, and preserved existing permissions/paths
- [x] T3.3: Smoke-test `--help`/`-h` (exit 0, side-effect free, examples/options shown), unknown args (exit 2), `-v`/`--verbose` diagnostics on stderr, default concise output, and valid `count --json` output on rendered/staged copies
- [x] T3.4: Apply updated module live, verify installed scripts support `--help`/`-v`, and confirm `pmacctd.service` remains active/enabled without reboot
- [x] T3.5: Update `.infrakit_tracks/tracks.md` status for `pmacct-quickfix-20261226-163152` to `✅ done` only after validation and verification pass
