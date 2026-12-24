# Implementation Tasks: pmacct quick fix

**Track**: `pmacct-quickfix-20261224-152856`
**Generated**: 2026-12-24
**Source Plan**: `.infrakit_tracks/tracks/pmacct-quickfix-20261224-152856/plan.md`

## Phase 1: Terraform wiring
- [x] T1.1: Add `ips_export_path = "/tmp/ips.txt"` to `locals` in `modules/pmacct/main.tf`
- [x] T1.2: Pass `ips_export_path` to `local_file.maintenance_cron` and `local_file.host_apply_script` template calls

## Phase 2: Templates
- [x] T2.1: Update `templates/pmacct-peer-maintenance.cron.tftpl` to run `export --window 1h --output /tmp/ips.txt` after `maintain` with `logger`
- [x] T2.2: Add `IPS_EXPORT_PATH` and require the cron export command in `templates/host-apply.sh.tftpl` verification

## Phase 3: Documentation and artifacts
- [x] T3.1: Update `modules/pmacct/README.md` to document hourly cron export to `/tmp/ips.txt`
- [x] T3.2: Update `modules/pmacct/.infrakit_context.md` with cron export behavior
- [x] T3.3: Append the `pmacct-quickfix-20261224-152856` entry to `modules/pmacct/.infrakit_changelog.md`

## Phase 4: Validation
- [x] T4.1: Run `terraform fmt -check -recursive` and isolated `terraform init -backend=false` / `terraform validate`
- [x] T4.2: Render templates, run `bash -n` on rendered scripts, verify rendered cron line contains both `maintain` and `export --window 1h --output /tmp/ips.txt`, and test export command logic on a temp SQLite database
- [x] T4.3: Re-apply module to live host; verify installed `/etc/cron.d/pmacct-peer-maintenance` contains the export command, `pmacctd.service` remains active, and `/tmp/ips.txt` export succeeds with expected format/permissions
- [x] T4.4: Mark all tasks complete, set track status to `✅ done`, and report validation results
