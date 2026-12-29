# Implementation Tasks: pmacct

**Track**: `pmacct-20261223-181225`
**Generated**: 2026-12-23
**Source Plan**: `.infrakit_tracks/tracks/pmacct-20261223-181225/plan.md`

## Phase 1: versions.tf
- [x] T1.1: Write `terraform {}` block with `required_version = ">= 1.6, < 2.0"`
- [x] T1.2: Write `required_providers {}` block pinning `hashicorp/local ~> 2.5` and `hashicorp/null ~> 3.2`

## Phase 2: variables.tf
- [x] T2.1: Declare variable `interface` (type `string`, optional, default `enp3s0`) with interface-name validation
- [x] T2.2: Declare variable `peer_port` (type `number`, optional, default `51414`) with integer range `1..65535` validation
- [x] T2.3: Declare variable `sqlite_db_path` (type `string`, optional, default `/var/lib/pmacct/peers.db`) with absolute safe-path validation, no `..`, not trailing slash
- [x] T2.4: Declare variable `retention_hours` (type `number`, optional, default `168`) with integer range `1..8760` validation
- [x] T2.5: Declare variable `cleanup_schedule` (type `string`, optional, default `15 * * * *`) with five-field safe-cron validation
- [x] T2.6: Declare variable `pmacctd_config_path` (type `string`, optional, default `/etc/pmacct/pmacctd.conf`) with absolute safe-path validation, no `..`, not trailing slash

## Phase 3: templates
- [x] T3.1: Create `templates/pmacctd.conf.tftpl` with metadata header, `daemonize: false`, `pcap_interface`, derived `pcap_filter` from `peer_port`, `plugins: sqlite3[peer_ingest]`, `aggregate[peer_ingest]: src_host`, `sql_db`, `sql_table: acct`, `sql_table_version: 1`, `sql_refresh_time: 60`, `sql_history: 1m`, `sql_history_roundoff: m`, `timestamps_since_epoch: true`
- [x] T3.2: Create `templates/pmacct-schema.sql.tftpl` with metadata comment, idempotent `acct` pmacct v1 schema using epoch-integer timestamps, `peers (ip TEXT PRIMARY KEY, last_seen INTEGER NOT NULL)`, `last_seen` index, and `PRAGMA journal_mode=WAL`
- [x] T3.3: Create `templates/pmacct-peer-maintenance.sh.tftpl` with metadata header, strict shell settings, absolute `PATH`, `sqlite3` invocation with `busy_timeout`, and CLI parsing for `maintain`/default and `count --window <1h|1d|1w|N> [--json]`
- [x] T3.4: Implement transactional raw ingest in maintenance script: `closed_before = now - 120s`, `BEGIN IMMEDIATE`, process only rows older than cutoff via temp processed-table/rowids, aggregate by `ip_src` with latest `COALESCE(stamp_updated, stamp_inserted)`, monotonic `ON CONFLICT` upsert into `peers`, delete only processed raw rows, `COMMIT`; rollback on failure
- [x] T3.5: Implement retention cleanup (`DELETE FROM peers WHERE last_seen < now - retention_hours*3600`) and rolling count queries for 1h/1d/1w with plain integer or JSON output
- [x] T3.6: Implement clear stderr errors/non-zero exits for invalid args, invalid windows, missing/locked DB, failed SQL, and concise logs for ingest/delete/prune/count actions
- [x] T3.7: Create `templates/pmacctd.service.tftpl` with metadata header, `ExecStart=/usr/sbin/pmacctd -f <config>`, `Restart=on-failure`, `RestartSec=5s`, `NoNewPrivileges=true`, minimal `CAP_NET_RAW` capability settings, `ProtectSystem=strict`, `ProtectHome=true`, `PrivateTmp=true`, `ReadWritePaths` for DB directory, and journald output
- [x] T3.8: Create `templates/pmacct-peer-maintenance.cron.tftpl` with metadata header, configured `cleanup_schedule`, root execution of maintenance `maintain`, and output/error logging via `/usr/bin/logger -t pmacct-peer-maintenance`
- [x] T3.9: Create `templates/host-apply.sh.tftpl` with metadata header, constants/paths, shell validations, and read-only `preflight` (required commands, interface exists/up, path collisions/ownership, DB not directory, systemd/cron/logger availability, pmacctd SQLite capability)
- [x] T3.10: Implement transactional `apply` in host-apply template: create directories, snapshot existing managed files/state/unit enable state, install config/schema/script/unit/cron atomically with ownership/modes, initialize/validate SQLite schema/WAL/permissions, `systemctl daemon-reload`, enable/restart `pmacctd.service`, verify service/schema/cron/script/`count --window 1h`, write `/var/lib/pmacct/state.json`
- [x] T3.11: Implement rollback in host-apply template: on install/schema/service/verify failure restore snapshotted files, reload systemd, restore previous service enable/runtime state, and exit non-zero with clear error
- [x] T3.12: Implement idempotent `destroy` in host-apply template: stop/disable module-owned service, remove only module-owned config/script/unit/cron/state files using metadata ownership checks, preserve SQLite database data

## Phase 4: main.tf
- [x] T4.1: Define locals for `required_metadata`, metadata headers, staging directory `/var/lib/pmacct/rendered`, runtime state path, schema path, maintenance script path, cron path, unit path, and `managed_files`
- [x] T4.2: Write `local_file.pmacctd_config` staging the rendered `pmacctd.conf` with args (`metadata_header`, `interface`, `peer_port`, `sqlite_db_path`) and `0644`
- [x] T4.3: Write `local_file.pmacct_schema` staging the rendered SQLite schema with metadata and `0644`
- [x] T4.4: Write `local_file.maintenance_script` staging the rendered maintenance script with all args and `0755`
- [x] T4.5: Write `local_file.pmacctd_unit` staging the rendered systemd unit with config/maintenance path args and `0644`
- [x] T4.6: Write `local_file.maintenance_cron` staging the rendered cron file with schedule/path args and `0644`
- [x] T4.7: Write `local_file.host_apply_script` staging the rendered host-apply orchestrator with all inputs/paths/metadata and `0755`
- [x] T4.8: Define `local.apply_triggers` including all rendered artifact content hashes and config inputs (`interface`, `peer_port`, `sqlite_db_path`, `retention_hours`, `cleanup_schedule`, `pmacctd_config_path`)
- [x] T4.9: Write `null_resource.preflight` with apply triggers and local-exec calling staged host-apply `preflight`, depending on staged files
- [x] T4.10: Write `null_resource.apply` with merged triggers including `preflight.id` and local-exec calling staged host-apply `apply`, explicitly depending on staged files and preflight
- [x] T4.11: Write `null_resource.destroy_pmacct` with static triggers and destroy-time local-exec invoking `/var/lib/pmacct/rendered/host-apply.sh destroy`, depending on staging and apply resources
- [x] T4.12: Define `local.runtime_state` read from `/var/lib/pmacct/state.json` after apply and produce `managed_files` list of persistent config/script/cron/unit paths

## Phase 5: outputs.tf
- [x] T5.1: Declare output `pmacctd_config_path` from `var.pmacctd_config_path`
- [x] T5.2: Declare output `sqlite_db_path` from `var.sqlite_db_path`
- [x] T5.3: Declare output `maintenance_script_path` from `local.maintenance_script_path`
- [x] T5.4: Declare output `cron_file_path` from `local.cron_file_path`
- [x] T5.5: Declare output `cleanup_schedule` from runtime state with fallback `var.cleanup_schedule` and `depends_on = [null_resource.apply]`
- [x] T5.6: Declare output `retention_hours` from runtime state with fallback `var.retention_hours` and `depends_on = [null_resource.apply]`
- [x] T5.7: Declare output `pmacctd_service_enabled` from runtime state fallback `false` and `depends_on = [null_resource.apply]`
- [x] T5.8: Declare output `host_changes_applied` from runtime state fallback `false` and `depends_on = [null_resource.apply]`
- [x] T5.9: Declare output `managed_files` from `local.managed_files`

## Phase 6: Documentation and InfraKit artifacts
- [x] T6.1: Write `modules/pmacct/README.md` with purpose, architecture, raw-to-peers ingest design, systemd/cron/files/paths, inputs table, outputs table, maintenance CLI usage/examples, and validation commands
- [x] T6.2: Write `modules/pmacct/.infrakit_context.md` summarizing module interface, resources, templates, state/paths, and security/design decisions
- [x] T6.3: Append the `pmacct-20261223-181225` entry to `modules/pmacct/.infrakit_changelog.md`

## Phase 7: Validation
- [x] T7.1: Run `terraform fmt -check -recursive` and fix formatting
- [x] T7.2: In an isolated copy, run `terraform init -backend=false`, `terraform validate`, and plan to a non-`.tf` plan path (e.g. `/tmp/opencode/pmacct.tfplan`)
- [x] T7.3: Render templates and run `bash -n` on rendered maintenance script and host-apply script; validate SQL schema/DDL with `sqlite3` on a temp database
- [x] T7.4: Test SQLite maintenance behavior on a temp DB: multiple IPs, duplicate updates, open-bin rows untouched by grace cutoff, monotonic `last_seen`, exact raw-row deletion, retention pruning, rolling 1h/1d/1w counts, `--json` output, and non-zero failure paths
- [x] T7.5: Test transactional failure rollback (simulated SQL failure/locked DB) and verify raw rows and `peers` remain consistent without loss or duplication
- [x] T7.6: Test host-apply preflight ownership collision failure, apply/idempotent re-apply with temp paths, rollback on injected verification failure, and destroy cleanup preserving SQLite data
- [x] T7.7: Verify `managed_files`/outputs/state JSON behavior and confirm no changes to `/opt/containers/transmission/data/settings.json` or existing transmission traffic-shaping configuration
- [x] T7.8: When host prerequisites (`pmacctd` SQLite support, `sqlite3`, cron, systemd) are available, validate live preflight/apply, `systemctl is-active/is-enabled pmacctd`, schema/service/cron checks, `maintenance count --window 1h`, and idempotent re-apply; document any prerequisite blocker clearly
- [x] T7.9: Update `.infrakit_tracks/tracks/pmacct-20261223-181225/tasks.md` checkboxes, append verification results, update `.infrakit_tracks/tracks.md` track status to `✅ done`, and confirm README acceptance

## Verification Results

- Final completion gate (2026-12-26):
  - `terraform fmt -check -recursive` — passed.
  - Isolated `terraform validate` — `Success! The configuration is valid.`
- Live host verification:
  - `/var/lib/pmacct/state.json` records `host_changes_applied: true` and `pmacctd_service_enabled: true`; `pmacctd` is `active` and `enabled`.
  - Managed scanner/parser/cron/unit files are installed with expected ownership and modes.
  - Prior validation covered rendered shell/Python/cron syntax, SQLite schema and transactional maintenance behavior, host-apply preflight/apply/rollback/destroy, scanner lock/rotation/parser/timeout behavior, and SSH scanner lock/extraction/XML/SQLite behavior.
  - Manual SSH scan utility remains manual-only; cron contains no SSH scan entry.
- README acceptance: `modules/pmacct/README.md` documents purpose, architecture, inputs/outputs, managed paths, maintenance CLI, port scanner, manual SSH scan utility with nmap timeouts, requirements, security, and validation commands.
