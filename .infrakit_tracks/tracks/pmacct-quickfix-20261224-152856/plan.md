# Quick-Fix Plan: pmacct

## Requirement

Modify the maintenance cron command so that the hourly run also exports rolling-window peer IP addresses to `/tmp/ips.txt` (one IP per line), in addition to its existing `maintain` ingest/prune/count/report job.

## Assumptions

- Keep the existing `cleanup_schedule` (default `15 * * * *`, hourly) and existing `maintain` execution unchanged; run the export immediately after `maintain` in the same scheduled entry.
- Export uses `--window 1h`, matching the hourly schedule, and overwrites `/tmp/ips.txt` atomically via the existing `export` subcommand (sorted unique IPs, one per line, mode `0600`).
- Keep the existing `logger -t pmacct-peer-maintenance` logging pattern for both commands.
- Define `/tmp/ips.txt` once as a Terraform local and pass it to the cron and host-apply templates so rendering and verification stay consistent.
- No Terraform input/output changes, schema changes, or new resource types; existing previously verified `hashicorp/local` (`local_file`) and `hashicorp/null` (`null_resource`) usage is unchanged.

## Infrastructure Context

| Property | Value |
|----------|-------|
| **Track** | `pmacct-quickfix-20261224-152856` |
| **Cloud Provider** | On-prem / bare metal (single Docker host) |
| **Module Directory** | `modules/pmacct/` |
| **New or Update** | Amend existing module |

## Input Variables Design

No changes.

| Variable | Type | Required | Default | Description | Validation |
|----------|------|----------|---------|-------------|------------|
| existing 6 variables | unchanged | unchanged | unchanged | unchanged | unchanged |

## Resources to Provision

No new Terraform resources. Existing `local_file.maintenance_cron` and `local_file.host_apply_script` content hashes change and trigger re-apply/install/verification.

| # | Resource Type | Name | Key Arguments (verified) | Purpose |
|---|---------------|------|--------------------------|---------|
| 1 | `local_file` | `maintenance_cron` | updated template content, `file_permission = "0644"` | Render cron entry running `maintain` and `export --window 1h --output /tmp/ips.txt` |
| 2 | `local_file` | `host_apply_script` | updated template content, `file_permission = "0755"` | Verify installed cron contains the export command and path |
| 3 | `null_resource` | `apply` | trigger changes on rendered cron/apply hashes | Re-install updated cron file and verify host state |

## Output Values Design

No changes.

| Output | Source | Description |
|--------|--------|-------------|
| existing 9 outputs | unchanged | unchanged |

## Tagging & Security

- Required metadata headers and module-ownership checks remain unchanged on all generated host files.
- `/tmp/ips.txt` is written by the root cron entry via the existing atomic `0600` export path; no IP list is written to logs (logger receives only the concise summary/errors).
- No secrets, new network exposure, provider/backend changes, or changes to Transmission.

## Planned Changes

1. `modules/pmacct/main.tf`:
   - add `ips_export_path = "/tmp/ips.txt"` to `locals`;
   - pass `ips_export_path` to `maintenance_cron` and `host_apply_script` templatefile calls.
2. `modules/pmacct/templates/pmacct-peer-maintenance.cron.tftpl`:
   - append a second cron command in the same schedule entry: `${maintenance_script_path} export --window 1h --output ${ips_export_path} 2>&1 | /usr/bin/logger -t pmacct-peer-maintenance`.
3. `modules/pmacct/templates/host-apply.sh.tftpl`:
   - add `IPS_EXPORT_PATH="${ips_export_path}"`;
   - extend cron verification to require the export command with `--window 1h --output /tmp/ips.txt`.
4. Update `modules/pmacct/README.md` and `modules/pmacct/.infrakit_context.md` to document the hourly export to `/tmp/ips.txt` and its format/permissions.
5. Append a `quick_fix` entry to `modules/pmacct/.infrakit_changelog.md`.
6. Validate with `terraform fmt -check -recursive`, isolated `terraform init -backend=false`/`validate`, rendered `bash -n`, shell test of the rendered cron command logic against a temp DB, live re-apply, cron content verification, and manual `export` verification writing `/tmp/ips.txt`.
