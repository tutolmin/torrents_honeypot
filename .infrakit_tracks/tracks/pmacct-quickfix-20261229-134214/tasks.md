# Implementation Tasks: pmacct

**Track**: `pmacct-quickfix-20261229-134214`
**Generated**: 2026-12-29
**Source Plan**: `.infrakit_tracks/tracks/pmacct-quickfix-20261229-134214/plan.md`

## Phase 1: README documentation

- [x] T1.1: Update `modules/pmacct/README.md` — add `## Port Scanning Workflow` between `## How It Works` and `## Usage` covering:
  - initial peer discovery (`pmacctd` BPF SYN capture into `acct`), hourly `maintain` upsert into `peers`, retention pruning;
  - explicit rationale for the 120-second ingest grace: `sql_history: 1m` + `sql_refresh_time: 60` means `stamp_inserted` marks the bucket start, the bucket stays active/updatable for ~60 seconds and can be finalized on the next 60-second refresh tick, so `stamp_inserted < now - 120` guarantees maintenance only processes closed/finalized rows and does not delete/race a row `pmacctd` may still update/insert;
  - hourly cron sequence (`maintain` → `export --window 1h --output /tmp/ips.txt` → `pmacct-port-scan`), lock behavior, pending/checked rotation/exclusion, `nmap` open-port scan and `ports(ip, port, checked_at)` upsert;
  - manual-only `pmacct-ssh-scan` path from `ports WHERE port = 22` through NSE `ssh-auth-methods` and XML parse to `targets` password-capable rows and unavailable-host cleanup;
  - timing/cadence summary, configuration knobs, and a compact end-to-end flow diagram.

## Phase 2: Module artifacts

- [x] T2.1: Update `modules/pmacct/.infrakit_context.md` — record the new end-to-end port scanning workflow README section.
- [x] T2.2: Append quick-fix entry to `modules/pmacct/.infrakit_changelog.md` for track `pmacct-quickfix-20261229-134214`.

## Phase 3: Validation and completion

- [x] T3.1: Run `tofu -chdir=modules/pmacct fmt -check`, isolated validation (`terraform validate` via offline mirror if needed), `git diff --check`, and verify README terminology/commands match the rendered templates and SQLite schema.
- [x] T3.2: Confirm `.terraform.lock.hcl` unchanged, no Terraform variable/output/resource changes, and preserve existing uncommitted workspace changes.
- [x] T3.3: Update `.infrakit_tracks/tracks.md` status for `pmacct-quickfix-20261229-134214` to `✅ done` only after validation passes.
