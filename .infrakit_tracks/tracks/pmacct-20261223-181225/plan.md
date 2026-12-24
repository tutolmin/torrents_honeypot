# Implementation Plan: pmacct

## Summary

Create a standalone Terraform module `modules/pmacct/` for the single on-premises host. The module configures `pmacctd` to capture incoming TCP SYN attempts to Transmission peer port `51414` on interface `enp3s0`, writes standard accounting rows to a local SQLite database, and installs a transactional maintenance utility/cron job that aggregates raw rows into a deduplicated `peers` table, prunes old peers, and reports unique-IP counts.

The module follows the existing project's `local_file` + `null_resource` host-rendering/apply pattern. It owns its configuration, maintenance script, systemd unit, cron file, and runtime state; it does not modify `modules/transmission`, the Transmission container, its `settings.json`, or existing traffic-shaping rules.

## Infrastructure Context

| Property | Value |
|----------|-------|
| **Track** | `pmacct-20261223-181225` |
| **Cloud Provider** | On-prem / bare metal (single Docker host) |
| **Module Directory** | `modules/pmacct/` |
| **Environment** | `prod` (single host) |
| **Spec** | `.infrakit_tracks/tracks/pmacct-20261223-181225/spec.md` |

## Tech Stack

| Component | Version |
|-----------|---------|
| Terraform | `>= 1.6, < 2.0` (installed: 1.17.3) |
| Provider: local | `hashicorp/local ~> 2.5` |
| Provider: null | `hashicorp/null ~> 3.2` |
| Host tools | `pmacctd` with SQLite output support, `sqlite3`, `cron`, `logger`, `systemd`, `ip` |

## Provider Schema Verification

No new Terraform resource types or provider arguments beyond the verified schemas used by the existing module:

| Resource | Verified arguments | Verified attributes |
|----------|--------------------|---------------------|
| `local_file` | Required: `filename`; optional: `content`, `file_permission`, `directory_permission` | `id`, `content_sha256` |
| `null_resource` | Optional: `triggers`; supports `provisioner "local-exec"` including `when = destroy` | `id` |

No provider or backend blocks are included; the live root configuration supplies them.

## External Tool Configuration Verification

The following `pmacctd` configuration keys were verified against pmacct `CONFIG-KEYS`:

- `daemonize`, `pcap_interface`, `pcap_filter`
- `plugins`, `aggregate`
- `sql_db`, `sql_table`, `sql_table_version`, `sql_refresh_time`, `sql_history`, `sql_history_roundoff`, `sql_startup_delay`
- `timestamps_since_epoch`

The standard SQLite v1 accounting schema fields were verified against pmacct `sql/pmacct-create-table_v1.sqlite3`: `mac_src`, `mac_dst`, `ip_src`, `ip_dst`, `src_port`, `dst_port`, `ip_proto`, `packets`, `bytes`, `stamp_inserted`, `stamp_updated`, with the primary key on `(mac_src, mac_dst, ip_src, ip_dst, src_port, dst_port, ip_proto, stamp_inserted)`.

## File Structure

```text
modules/pmacct/
├── main.tf
├── variables.tf
├── outputs.tf
├── versions.tf
├── README.md
├── .infrakit_context.md
├── .infrakit_changelog.md
└── templates/
    ├── pmacctd.conf.tftpl
    ├── pmacct-schema.sql.tftpl
    ├── pmacct-peer-maintenance.sh.tftpl
    ├── pmacctd.service.tftpl
    ├── pmacct-peer-maintenance.cron.tftpl
    └── host-apply.sh.tftpl
```

`modules/pmacct/rendered/` is runtime staging output and remains ignored by git (already covered by the repository `.gitignore` `rendered/` rule).

## Input Variables Design

| Variable | Type | Required | Default | Description | Validation |
|----------|------|----------|---------|-------------|------------|
| `interface` | string | no | `enp3s0` | Interface monitored by `pmacctd` | `^[A-Za-z0-9_.-]{1,15}$` |
| `peer_port` | number | no | `51414` | Destination TCP port for SYN BPF filter | integer `1..65535` |
| `sqlite_db_path` | string | no | `/var/lib/pmacct/peers.db` | Local SQLite database path | absolute safe path `^/[A-Za-z0-9._/-]+$`, no `..` path segment, not trailing slash |
| `retention_hours` | number | no | `168` | Hours to retain peer rows before cleanup | integer `1..8760` |
| `cleanup_schedule` | string | no | `15 * * * *` | Five-field cron schedule for maintenance | exactly 5 whitespace-separated fields; safe cron chars only |
| `pmacctd_config_path` | string | no | `/etc/pmacct/pmacctd.conf` | Path to rendered `pmacctd` config | absolute safe path `^/[A-Za-z0-9._/-]+$`, no `..` path segment, not trailing slash |

The BPF filter is derived in the template from `peer_port` and is not a free-form variable:

```text
tcp and dst port <peer_port> and tcp[tcpflags] & tcp-syn != 0 and tcp[tcpflags] & tcp-ack == 0
```

### Variable-to-Resource Mapping

| Variable | Resource / Template | Argument / Use |
|----------|---------------------|----------------|
| `var.interface` | `local_file.host_apply_script`, `local_file.pmacctd_config` via `main.tf` args | `pcap_interface` in `pmacctd` config and shell preflight interface validation |
| `var.peer_port` | `local_file.host_apply_script`, `local_file.pmacctd_config` via `main.tf` args | Rendered `pcap_filter` destination port and preflight range validation |
| `var.sqlite_db_path` | `local_file.pmacctd_config`, `local_file.host_apply_script` | `sql_db[peer_ingest]`, SQLite schema initialization, maintenance script DB path |
| `var.retention_hours` | `local_file.host_apply_script`, `local_file.host_apply_script` runtime state | `DELETE` cutoff in maintenance script; state/output value |
| `var.cleanup_schedule` | `local_file.maintenance_cron`, `local_file.host_apply_script` | `/etc/cron.d/pmacct-peer-maintenance` schedule and state/output value |
| `var.pmacctd_config_path` | `local_file.pmacctd_config` via `main.tf` args | Installed `pmacctd` config path and output |

## Output Values Design

| Output | Source Expression | Description |
|--------|-------------------|-------------|
| `pmacctd_config_path` | `var.pmacctd_config_path` | Managed `pmacctd` config path |
| `sqlite_db_path` | `var.sqlite_db_path` | Local SQLite database path |
| `maintenance_script_path` | `local.maintenance_script_path` (`/usr/local/sbin/pmacct-peer-maintenance`) | Maintenance CLI script path |
| `cron_file_path` | `local.cron_file_path` (`/etc/cron.d/pmacct-peer-maintenance`) | Managed cron file path |
| `cleanup_schedule` | `try(local.runtime_state.cleanup_schedule, var.cleanup_schedule)` with `depends_on = [null_resource.apply]` | Applied cron schedule |
| `retention_hours` | `try(local.runtime_state.retention_hours, var.retention_hours)` with `depends_on = [null_resource.apply]` | Applied retention period in hours |
| `pmacctd_service_enabled` | `try(local.runtime_state.pmacctd_service_enabled, false)` with `depends_on = [null_resource.apply]` | Whether `pmacctd` service is enabled |
| `host_changes_applied` | `try(local.runtime_state.host_changes_applied, false)` with `depends_on = [null_resource.apply]` | Whether host apply/verification succeeded |
| `managed_files` | `compact([var.pmacctd_config_path, local.maintenance_script_path, local.cron_file_path, local.pmacctd_unit_path])` | Persistent module-managed files |

## Tagging Strategy

`local_file` and `null_resource` have no native cloud tags. Per `.infrakit/coding-style.md` and `.infrakit/tagging-standard.md`, define `local.required_metadata` once:

```hcl
required_metadata = {
  "managed-by" = "terraform"
  environment  = "prod"
  project      = "torrent-performance-optimization"
}
```

Render the metadata header into every generated host artifact using comment syntax valid for the file type (`#` for shell, systemd, and cron; `!` for `pmacctd.conf`; `--` for SQL schema). Host apply ownership checks rely on this metadata at final file paths so existing unowned files are never overwritten.

## Resources to Provision

| # | Resource Type | Name | Arguments | Purpose |
|---|---------------|------|-----------|---------|
| 1 | `local_file` | `pmacctd_config` | `filename = "${local.staging_dir}/pmacctd.conf"`, template args (metadata, interface, peer_port, sql_db_path), `0644` | Stage rendered `pmacctd` configuration |
| 2 | `local_file` | `pmacct_schema` | `filename = "${local.staging_dir}/pmacct-schema.sql"`, template args (metadata), `0644` | Stage SQLite schema/bootstrap SQL |
| 3 | `local_file` | `maintenance_script` | `filename = "${local.staging_dir}/pmacct-peer-maintenance"`, template args (metadata, retentions/paths/grace), `0755` | Stage maintenance ingest/cleanup/count script |
| 4 | `local_file` | `pmacctd_unit` | `filename = "${local.staging_dir}/pmacctd.service"`, template args (metadata, config path), `0644` | Stage systemd unit with `Restart=on-failure`, minimal capabilities, journald logging |
| 5 | `local_file` | `maintenance_cron` | `filename = "${local.staging_dir}/pmacct-peer-maintenance.cron"`, template args (metadata, cleanup_schedule, script/logger paths), `0644` | Stage `/etc/cron.d/pmacct-peer-maintenance` cron entry |
| 6 | `local_file` | `host_apply_script` | `filename = "${local.staging_dir}/host-apply.sh"`, template args (all inputs/paths/metadata), `0755` | Stage transactional preflight/apply/rollback/destroy orchestrator |
| 7 | `null_resource` | `preflight` | `triggers` include render hashes and inputs; `local-exec` `/bin/bash <staged host-apply> preflight` | Read-only prerequisite/input/ownership validation |
| 8 | `null_resource` | `apply` | `triggers` merge apply triggers + preflight id; `local-exec` `/bin/bash <staged host-apply> apply` | Transactional host apply, schema bootstrap, service/cron install, verification, state JSON |
| 9 | `null_resource` | `destroy_pmacct` | Static triggers; destroy-time `local-exec` `/bin/bash /var/lib/pmacct/rendered/host-apply.sh destroy`; `depends_on` config/scripts/apply | Stop/disable module service and remove module-owned files/cron/unit on destroy while preserving SQLite data |

## Runtime Paths and Host Apply Design

| Purpose | Path |
|---------|------|
| Staging directory | `/var/lib/pmacct/rendered/` |
| SQLite DB (default) | `/var/lib/pmacct/peers.db` |
| Runtime state | `/var/lib/pmacct/state.json` |
| Rollback snapshot | `/var/lib/pmacct/snapshot/` + snapshot metadata |
| `pmacctd` config (default) | `/etc/pmacct/pmacctd.conf` |
| Maintenance script | `/usr/local/sbin/pmacct-peer-maintenance` |
| Cron file | `/etc/cron.d/pmacct-peer-maintenance` |
| Systemd unit | `/etc/systemd/system/pmacctd.service` |
| Staged schema SQL | `/var/lib/pmacct/rendered/pmacct-schema.sql` |

### `pmacctd` configuration

Render a module-owned config with:

```text
daemonize: false
pcap_interface: <interface>
pcap_filter: tcp and dst port <peer_port> and tcp[tcpflags] & tcp-syn != 0 and tcp[tcpflags] & tcp-ack == 0
plugins: sqlite3[peer_ingest]
aggregate[peer_ingest]: src_host
sql_db[peer_ingest]: <sqlite_db_path>
sql_table[peer_ingest]: acct
sql_table_version[peer_ingest]: 1
sql_refresh_time[peer_ingest]: 60
sql_history[peer_ingest]: 1m
sql_history_roundoff[peer_ingest]: m
timestamps_since_epoch: true
```

The `1m` history bin with 60-second refresh bounds raw rows; maintenance uses a `120`-second grace period so only closed bins are ingested and deleted.

### SQLite schema and bootstrap

`templates/pmacct-schema.sql.tftpl` contains idempotent DDL:

- `acct` table matching pmacct v1 columns with timestamp fields stored as Unix epoch integers (`timestamps_since_epoch: true`);
- `peers (ip TEXT PRIMARY KEY, last_seen INTEGER NOT NULL)` with an index on `last_seen`;
- `PRAGMA journal_mode=WAL` and schema setup using `CREATE TABLE IF NOT EXISTS`.

Host apply initializes/validates the database via `sqlite3` before starting/restarting `pmacctd`, sets restrictive ownership/permissions (`0600` for the DB and `0750` for module directories, adjusted for custom parent paths), and verifies expected tables/columns.

### Maintenance script CLI

`templates/pmacct-peer-maintenance.sh.tftpl` is a standalone Bash script using `sqlite3` with fixed absolute `PATH`, `set -Eeuo pipefail`, and a connection `busy_timeout`:

- `maintain` (default): 
  1. calculate `closed_before = now - 120s`;
  2. inside one `BEGIN IMMEDIATE` transaction, copy eligible raw rows (`stamp_inserted < closed_before`) into a temp table of processed rowids/aggregates, upsert by `ip_src` with `last_seen = MAX(existing, latest_coalesced_timestamp)`, delete exactly those processed raw rows, commit;
  3. delete `peers` where `last_seen < now - retention_hours * 3600`;
  4. print rolling counts for 1h, 1d, 1w.
- `count --window <1h|1d|1w|N>`: validate positive window, calculate hours, run `SELECT COUNT(*) FROM peers WHERE last_seen >= now - window_seconds`; print plain integer or `{"window_hours": N, "unique_ips": N}` with `--json`.
- Unknown arguments, invalid window, missing/locked DB, or SQL failure print a clear stderr error and exit non-zero.
- Logs a concise summary (raw rows ingested/deleted, peers pruned, counts) to stdout/stderr; cron pipes output to `logger -t pmacct-peer-maintenance`.

### Systemd unit

`templates/pmacctd.service.tftpl` installs a module-owned unit with:

- `ExecStart=/usr/sbin/pmacctd -f <pmacctd_config_path>` (preflight verifies binary path or reports actionable prerequisite error);
- `Restart=on-failure`, `RestartSec=5s`;
- `NoNewPrivileges=true`, minimal `CapabilityBoundingSet`/`AmbientCapabilities` for packet capture (`CAP_NET_RAW`), `ProtectSystem=strict`, `ProtectHome=true`, `PrivateTmp=true`, and `ReadWritePaths` only for the SQLite directory;
- journald logging by default (`StandardOutput=journal`, `StandardError=journal`).

### Cron entry

`templates/pmacct-peer-maintenance.cron.tftpl` renders `/etc/cron.d/pmacct-peer-maintenance` with the configured five-field schedule (default `15 * * * *`), root execution of `/usr/local/sbin/pmacct-peer-maintenance maintain`, and output piped to `/usr/bin/logger -t pmacct-peer-maintenance`.

### Host apply orchestrator and state

`templates/host-apply.sh.tftpl` implements `preflight`, `apply`, `destroy` and rollback:

- **Preflight (read-only):** root command availability checks (`pmacctd`, `sqlite3`, `systemctl`, `logger`, `ip`), configured interface exists/up, input revalidation, path collision/ownership checks for all final files, DB path not a directory, systemd/cron availability, and `pmacctd` SQLite capability check; fail clearly without host changes.
- **Apply (transactional):** create module directories; snapshot existing managed files/state/systemd enable state; install config, maintenance script, unit, and cron file atomically with ownership/modes; bootstrap SQLite schema/WAL/permissions; `systemctl daemon-reload`, enable/start/restart `pmacctd.service`; verify service active/enabled, unit config/schedule, DB schema/writability/quick check, maintenance script executable and `count --window 1h` exits 0; write `/var/lib/pmacct/state.json`; on any failure rollback files and service/runtime enable state, then fail non-zero.
- **Verify/state:** state JSON records `pmacctd_config_path`, `sqlite_db_path`, `maintenance_script_path`, `cron_file_path`, `cleanup_schedule`, `retention_hours`, `pmacctd_service_enabled`, `host_changes_applied`, `applied_at`, and module version. Outputs read this state via `local.runtime_state`.
- **Destroy:** remove module-owned cron/unit/config/script files only when metadata ownership matches, stop/disable the module-owned service, remove runtime state, and leave SQLite database data in place.

## Implementation Phases

1. **`versions.tf`** — Declare Terraform `>= 1.6, < 2.0` and pinned `hashicorp/local ~> 2.5`, `hashicorp/null ~> 3.2`.
2. **`variables.tf`** — Declare the 6 spec variables with types, defaults, descriptions, and validations.
3. **Templates** — Create `pmacctd.conf`, SQLite schema, maintenance script, systemd unit, cron file, and host-apply templates with metadata headers and safe escaping.
4. **`main.tf`** — Define locals (metadata, paths, staging, runtime state, managed files), `local_file` staging resources, apply triggers, `null_resource.preflight`, `null_resource.apply`, and `null_resource.destroy_pmacct`.
5. **`outputs.tf`** — Declare all 9 spec outputs with descriptions and state dependencies.
6. **Documentation and InfraKit artifacts** — Write `README.md`, `.infrakit_context.md`, append `.infrakit_changelog.md`, and document validation/maintenance CLI.
7. **Validation** — Run Terraform formatting/validation in an isolated copy, render templates and check shell syntax, test SQLite schema/ingest/cleanup/count behavior and failure atomicity against a temporary database, test ownership/rollback/idempotency paths, and check live preflight/apply only when host prerequisites are installed.

## Constraints from coding-style.md

- No `provider` or `backend` blocks in the module; live root config supplies them.
- All variables and outputs require explicit descriptions/types; constrained inputs require validation blocks.
- Never hardcode secrets, passwords, or API keys; no sensitive data is required by this module.
- No `local_file`/`null_resource` cloud tags; every generated host artifact carries the required metadata header in syntax-appropriate comments.
- State and `.terraform` files remain git-ignored; never commit `terraform.tfstate`.
- Never modify or read `/opt/containers/transmission/data/settings.json` or existing traffic-shaping configuration.
- Validation is a hard gate: `terraform fmt -check -recursive`, isolated `terraform init -backend=false`/`validate`/plan, rendered `bash -n`, and SQLite behavior tests must pass before completion.

## Known Challenges

- **pmacct standard schema vs custom upsert:** pmacct writes standard accounting rows (`acct` v1) and does not natively upsert into a custom `peers` table; the maintenance script must implement the transactional raw-to-peers migration and only delete processed rows.
- **Open time bins:** pmacct updates rows within the active `sql_history` bin; ingest must only process rows older than the 120-second grace period to avoid deleting rows pmacct may still update.
- **SQLite concurrency:** `pmacctd` and cron are concurrent writers; WAL mode, `busy_timeout`, short write transactions, and exact row deletion are required to avoid lock errors or data loss.
- **Timestamp consistency:** `timestamps_since_epoch: true` and `MAX(existing, new)` prevent timezone/format mismatches and backwards `last_seen` updates.
- **Least-privilege capture service:** `pmacctd` needs packet-capture capabilities but should not run as an unrestricted root shell service; unit hardening must still allow it to read config and write only the DB directory.
- **Installation prerequisites:** OS package installation is out of scope; preflight must surface missing `pmacctd`/SQLite/cron/systemd clearly without partial changes.

## Design Decisions

- Use `sql_table_version: 1` (`acct` standard table) with `aggregate[peer_ingest]: src_host`, `sql_history: 1m`, `sql_refresh_time: 60`, `sql_history_roundoff: m`, `timestamps_since_epoch: true`.
- Store `peers.last_seen` as Unix epoch seconds (UTC) and use `MAX(peers.last_seen, excluded.last_seen)` for monotonic updates.
- Process raw rows older than 120 seconds (greater than refresh/history bin) in one `BEGIN IMMEDIATE` transaction with temp processed-row tracking and exact deletion.
- Expose maintenance CLI `maintain` and `count --window ... [--json]` with non-zero failures and journal/cron logging.
- Install a module-owned `pmacctd.service` with `Restart=on-failure` and minimal capabilities, plus a module-owned cron file using `logger`.
- Preserve SQLite database data on module destroy while removing module-owned runtime/config artifacts.
- No helper daemon, no network service, no Transmission modification, and no changes to existing Terraform modules.

## Validation Plan

- `terraform fmt -check -recursive`.
- Isolated copy: `terraform init -backend=false`, `terraform validate`, plan to `/tmp/opencode/pmacct.tfplan` (never a `.tf` plan artifact).
- Rendered templates: `bash -n` for maintenance script and host-apply script; SQL syntax and schema via `sqlite3 :memory:`/temp DB.
- Temp SQLite test: initialize schema; insert `acct` rows for multiple IPs/timestamps including duplicate IPs, open-bin rows, and old rows; run `maintain`; verify monotonic `last_seen`, no duplicate peers, only closed raw rows removed, retention deletion, counts for 1h/1d/1w, `count --window ... --json`, and non-zero failures; simulate failure/lock to verify transaction rollback/no loss.
- Host apply unit-style tests with temp paths/owned files: preflight refusal for unowned collisions/missing prerequisites, idempotent re-apply, rollback restore on injected install/verify failure, destroy cleanup preserving DB.
- Live validation when prerequisites are present: preflight then apply, `systemctl is-active/is-enabled pmacctd`, schema/service/cron checks, `count --window 1h`, idempotent re-apply; leave intentional state clean and document results.
