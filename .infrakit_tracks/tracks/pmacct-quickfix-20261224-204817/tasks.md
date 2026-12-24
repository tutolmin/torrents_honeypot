# Implementation Tasks: pmacct

**Track**: `pmacct-quickfix-20261224-204817`
**Generated**: 2026-12-24
**Source Plan**: `.infrakit_tracks/tracks/pmacct-quickfix-20261224-204817/plan.md`

## Phase 1: Scanner template

- [x] T1.1: Add fixed timeout constants (`HOST_TIMEOUT="120s"`, `SCRIPT_TIMEOUT="60s"`) to `modules/pmacct/templates/pmacct-ssh-scan.sh.tftpl`
- [x] T1.2: Update nmap invocation to include `--host-timeout "$HOST_TIMEOUT" --script-timeout "$SCRIPT_TIMEOUT"` while preserving existing scan flags/args, and keep existing non-zero nmap failure behavior/error message

## Phase 2: Documentation and artifacts

- [x] T2.1: Update `modules/pmacct/README.md` with nmap per-host/per-script timeout behavior, updated invocation, and timeout failure semantics
- [x] T2.2: Update `modules/pmacct/.infrakit_context.md` with timeout constants, nmap flags, and unavailable handling
- [x] T2.3: Append quick-fix entry to `modules/pmacct/.infrakit_changelog.md` for track `pmacct-quickfix-20261224-204817`

## Phase 3: Validation and live verification

- [x] T3.1: Run `terraform fmt -check -recursive` and isolated `terraform init -backend=false` / `terraform validate`
- [x] T3.2: Render templates and run `bash -n` for scanner/host-apply, Python `ast.parse` for parser, and `sh -n` for unchanged cron
- [x] T3.3: Update and run functional tests: nmap stub verifies exact updated flags including `--host-timeout 120s --script-timeout 60s`; add XML fixture coverage for timed-out host without script/port result classified unavailable and removed from `ports`/`targets`; existing lock/extraction/symlink/XML/SQLite tests pass
- [x] T3.4: Terminate the currently hung scan process/child safely, apply live module update with `-var 'pmacctd_config_path=/etc/pmacct/pmacctd-peer.conf'`, and verify installed scripts, timeout flags, unchanged cron, preserved SQLite data/schema, and active/enabled `pmacctd.service`
- [x] T3.5: Update `.infrakit_tracks/tracks.md` status for `pmacct-quickfix-20261224-204817` to `✅ done`
