# Quick-Fix Plan: pmacct

## Requirement

`pmacctd` on the host logs repeated `ERROR ( peer_ingest/sqlite3 ): no such column: vlan_in` and inserts no raw accounting rows into `/var/lib/pmacct/peers.db`.

## Root Cause

The module's `pmacctd` config left `sql_optimize_clauses` at its default (`false`). With `HAVE_L2` enabled in the installed Debian `pmacct` build, `pmacct` builds an all-true default column bitmap that includes L2/VLAN columns such as `vlan_in` even though the schema only defines the minimal v1 columns and the configuration aggregates only `src_host`. SQLite rejects the generated INSERT/UPDATE because `acct` has no `vlan_in` column.

Verified in an isolated temp SQLite database with `pmacctd` 1.7.8: adding `sql_optimize_clauses: true` makes `pmacctd` generate SQL using only the configured primitive (`ip_src`), counters, and timestamps, and records are inserted successfully into the existing `acct` schema.

## Assumptions

- Fix the module's rendered `pmacctd` configuration rather than adding unused L2/VLAN columns to the schema or enabling traffic shaping.
- Keep the existing SQLite schema/table names, maintenance ingest logic, CLI, and systemd/cron behavior unchanged.
- Apply the updated configuration on the live host after validating so capture starts recording rows again.

## Infrastructure Context

| Property | Value |
|----------|-------|
| **Track** | `pmacct-quickfix-20261223-231824` |
| **Cloud Provider** | On-prem / bare metal (single Docker host) |
| **Module Directory** | `modules/pmacct/` |
| **New or Update** | Amend existing module |

## Input Variables Design

No input variable changes.

| Variable | Type | Required | Default | Description | Validation |
|----------|------|----------|---------|-------------|------------|
| `interface` | `string` | no | `enp3s0` | unchanged | unchanged |
| `peer_port` | `number` | no | `51414` | unchanged | unchanged |
| `sqlite_db_path` | `string` | no | `/var/lib/pmacct/peers.db` | unchanged | unchanged |
| `retention_hours` | `number` | no | `168` | unchanged | unchanged |
| `cleanup_schedule` | `string` | no | `15 * * * *` | unchanged | unchanged |
| `pmacctd_config_path` | `string` | no | `/etc/pmacct/pmacctd.conf` | unchanged | unchanged |

## Resources to Provision

No new resources or provider schema changes; existing `hashicorp/local` and `hashicorp/null` schema usage remains verified from the parent track.

| # | Resource Type | Name | Key Arguments (verified) | Purpose |
|---|---------------|------|--------------------------|---------|
| 1 | `local_file` | `pmacctd_config` | updated template content | Render `sql_optimize_clauses: true` into the managed config |
| 2 | `null_resource` | `apply` | trigger changes on config content hash | Re-apply updated config, restart `pmacctd`, and verify runtime state |

## Output Values Design

No output changes.

| Output | Source | Description |
|--------|--------|-------------|
| existing 9 outputs | unchanged | unchanged |

## Tagging & Security

- Required metadata headers remain unchanged on all generated files.
- No new secrets, variables, or network exposure.
- Least-privilege systemd unit and file permissions remain unchanged.
- Preflight/apply/rollback behavior is preserved; host apply will be validated before live deployment.

## Planned Changes

1. Add `sql_optimize_clauses: true` to `modules/pmacct/templates/pmacctd.conf.tftpl` with a brief explanatory comment.
2. Strengthen `host-apply.sh.tftpl` verification to require `sql_optimize_clauses: true` in the installed config, preventing regression.
3. Update `modules/pmacct/README.md` and `modules/pmacct/.infrakit_context.md` to document why optimized clauses are required for the minimal v1 schema.
4. Append a `quick_fix` entry to `modules/pmacct/.infrakit_changelog.md`.
5. Validate with `terraform fmt -check -recursive`, isolated `terraform init -backend=false`/`validate`, rendered `bash -n`, a temp `pmacctd` capture test verifying no `vlan_in` error and row insertion, and live apply/verification on the host.

## Validation Gate

- `terraform fmt -check -recursive`
- Isolated `terraform init -backend=false` and `terraform validate`
- Rendered `bash -n` for maintenance and host-apply scripts
- Temp SQLite + real `pmacctd` synthetic SYN test: no SQLite errors, `acct` row created
- Live re-apply using the existing host configuration path; verify `pmacctd` active and journal has no `vlan_in` errors, and `acct` receives rows
