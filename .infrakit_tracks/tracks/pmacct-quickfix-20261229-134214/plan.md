# Quick-Fix Plan: pmacct

## Requirement

Add a README section describing the end-to-end port scanning workflow: how peer IPs first enter the SQLite database, when they are scanned for open TCP ports, and when/how they are probed for SSH capabilities.

## Assumptions

- This is a documentation-only change in `modules/pmacct/README.md`; no Terraform variables, outputs, resources, templates, scripts, providers, or state change.
- The new `## Port Scanning Workflow` section will sit after the existing `## How It Works` section (including `### Managed Paths`) and before `## Usage`, summarizing the lifecycle and pointing readers to the detailed `## Maintenance CLI`, `## Port Scanner`, and `## Manual SSH Scan Utility` sections.
- The workflow description must match the implemented behavior exactly:
  - `pmacctd` captures inbound TCP SYN attempts to `peer_port` (`51414` by default) on `interface` (`enp4s0` by default) and writes aggregated raw rows to `acct`.
  - Hourly cron (`cleanup_schedule`, default `15 * * * *`) runs `maintain`, then `export --window 1h --output /tmp/ips.txt`, then `pmacct-port-scan`.
  - `maintain` only ingests raw `acct` rows older than 120 seconds, upserts `peers(ip, last_seen)`, deletes processed raw rows, prunes peers older than `retention_hours` (default `168`), and reports rolling `1h`/`1d`/`1w` counts.
  - Explicitly explain the 120-second ingest grace: `pmacctd` uses a 1-minute accounting history (`sql_history: 1m`, `sql_history_roundoff: m`) with a 60-second refresh cycle (`sql_refresh_time: 60`). `stamp_inserted` marks the start of a minute bucket, so that bucket may still be receiving packets and updated by `pmacctd` for up to ~60 seconds, and its final flush can occur on the next 60-second refresh tick. The 120-second grace covers both the active 1-minute bin and one refresh cycle plus timing skew; it ensures maintenance only selects closed/finalized rows (`stamp_inserted < now - 120`), avoiding deleting or ingesting a row that `pmacctd` may still update/insert (which could lose counts or race with an in-flight write). This adds an intentional visibility lag before a raw row is promoted into `peers`.
  - `pmacct-port-scan` acquires `/tmp/pmacct-port-scan.lock`, rotates `/tmp/ips_pending.txt` to `/tmp/ips_checked.txt`, rotates `/tmp/ips.txt` to `/tmp/ips_pending.txt`, scans pending IPs not excluded by checked with `nmap -Pn -p "$SCAN_PORTS" ... -T4 -oG /tmp/nmap.out` (`scan_ports` default `22`), and upserts open TCP observations into `ports(ip, port, checked_at)` in one SQLite transaction.
  - `pmacct-ssh-scan` is manual only (not scheduled by cron), root-only, and lock-protected. It extracts unique `ports` hosts with `port = 22`, runs `nmap -p22 -sV --script ssh-auth-methods --script-args="ssh.user=andrei" --host-timeout 120s --script-timeout 60s` into XML, then `pmacct-ssh-scan-parse` transactionally replaces `targets WHERE port = 22`, removes unavailable hosts from `ports` and `targets`, records service product/version in `targets` only for available hosts whose `ssh-auth-methods` output includes `password`, leaves reachable non-password hosts in `ports`, and preserves `acct`/`peers`.
- Include compact visual flow, cadence/timing expectations, configuration knobs (`cleanup_schedule`, `retention_hours`, `scan_ports`, `peer_port`), and explicit note that capability probing is manual rather than automatic.
- Preserve all existing uncommitted workspace changes; do not modify prior `pmacct`/`transmission` work.

## Infrastructure Context

| Property | Value |
|----------|-------|
| **Track** | `pmacct-quickfix-20261229-134214` |
| **Cloud Provider** | On-prem / bare metal (single Docker host) |
| **Module Directory** | `modules/pmacct/` |
| **New or Update** | amend existing (documentation only) |

## Input Variables Design

No variable changes.

| Variable | Type | Required | Default | Description | Validation |
|----------|------|----------|---------|-------------|------------|
| _(none)_ | — | — | — | Existing variables unchanged | — |

## Resources to Provision

No new or changed Terraform resources, arguments, outputs, or provider schema usage. Provider schema verification: N/A — documentation-only change; existing `local_file` and `null_resource` resources are untouched.

| # | Resource Type | Name | Key Arguments (verified) | Purpose |
|---|---------------|------|--------------------------|---------|
| — | none | — | — | No infrastructure changes |

### Modified Files

| File | Change |
|------|--------|
| `modules/pmacct/README.md` | Add `## Port Scanning Workflow` section documenting discovery/ingest, why raw `acct` rows wait 120 seconds relative to the 1-minute history bin and 60-second refresh cycle, hourly export/scan, port rotation/exclusion, `ports` upserts, manual SSH capability probing, `targets` classification, timing, configuration controls, and database lifecycle |
| `modules/pmacct/.infrakit_context.md` | Record the new end-to-end workflow documentation section |
| `modules/pmacct/.infrakit_changelog.md` | Append quick-fix entry for track `pmacct-quickfix-20261229-134214` |

## Output Values Design

No output changes.

| Output | Source | Description |
|--------|--------|-------------|
| _(none)_ | — | Existing outputs unchanged |

## Tagging & Security

- No resources added or changed, so metadata headers and required tags remain untouched.
- README text describes existing behavior without adding secrets, IP lists, or credentials; documents that scanners log counts/status only and that `/tmp` files are root-owned `0600`.
- Security-relevant boundaries are called out: port scanner/cron is scheduled; SSH capability probing is manual, root-only, lock-protected, and destructive only to stale `targets`/unavailable `ports` rows via transactional updates.

## Validation Plan

- Documentation-only change; no live Terraform apply or state changes required.
- Run `tofu -chdir=modules/pmacct fmt -check` (and `terraform fmt -check -recursive` if OpenTofu is unavailable).
- Run `terraform validate` against `modules/pmacct` using the offline provider mirror if OpenTofu cannot resolve providers offline; ensure `.terraform.lock.hcl` remains unchanged and `terraform.tfstate` ownership is preserved.
- Run `git diff --check` and verify the new README section references the actual script/table/timer names and does not contradict existing README sections.
- Mark track done only after validation passes; leave all changes uncommitted.
