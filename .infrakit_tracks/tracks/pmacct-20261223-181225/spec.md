# Specification: pmacct

## Description

A standalone Terraform module for the single on-premises Docker host that uses `pmacctd` to observe Transmission peer connection attempts on TCP port `51414` on interface `enp3s0` and maintains a deduplicated local SQLite store of source IP addresses with their most recent `last_seen` timestamp. A periodic maintenance utility removes stale entries and exposes unique-IP counts for rolling time windows.

## Cloud Provider

**Provider**: On-prem / bare metal (single Docker host)
**Service**: pmacct (`pmacctd` + SQLite output), SQLite, systemd, cron

## Project Type

Greenfield (Create new)

## How It Should Work

- `pmacctd` listens on `interface` (`enp3s0`) using a BPF filter for TCP SYN connection attempts to destination port `peer_port` (`51414`):
  `tcp and dst port 51414 and tcp[tcpflags] & tcp-syn != 0 and tcp[tcpflags] & tcp-ack == 0`.
- Captured traffic is aggregated by `src_host` and written by `pmacctd` using its standard SQLite SQL output schema (for example `sql_table_version: 1`, table `acct`) to the configured local SQLite database. The module does not require `pmacctd` itself to perform upserts into the final `peers` table.
- SQLite contains the pmacct raw accounting table plus a `peers` table with `ip` as `PRIMARY KEY` and `last_seen` as the UTC timestamp of the latest observed attempt. Repeated source IPs update the existing `peers` row via `INSERT ... ON CONFLICT(ip) DO UPDATE SET last_seen = MAX(peers.last_seen, excluded.last_seen)`, so only one row per IP is kept and timestamps never move backwards.
- The maintenance script runs on the configured cron schedule (default hourly at minute 15) and performs, in order:
  1. **Transactional raw-data ingest:** within a `BEGIN IMMEDIATE` SQLite transaction, read finalized/closed raw rows from the pmacct table, aggregate them by source IP using the latest pmacct timestamp (`COALESCE(stamp_updated, stamp_inserted)`), upsert them into `peers` with monotonic `last_seen`, delete exactly the processed raw rows, and commit. A failure rolls back both upsert and delete so rows are neither lost nor duplicated.
  2. **Retention cleanup:** delete `peers` rows whose `last_seen` is older than `retention_hours` before the current time.
  3. **Counts/reporting:** provide unique-IP counts for rolling intervals ending at query time using `COUNT(*)` with `last_seen` cutoffs (at least 1 hour, 1 day, and 1 week when retained).
- **Maintenance CLI contract:** the maintenance script supports:
  - `maintain` (or no arguments) — performs raw ingest, retention cleanup, and prints default rolling counts for 1 hour / 1 day / 1 week;
  - `count --window <1h|1d|1w|N>` — returns the unique-IP count for the requested rolling window (`N` in hours); human-readable integer by default, or JSON `{"window_hours": N, "unique_ips": N}` with `--json`;
  - non-zero exit code with a clear error on stderr for invalid arguments, unavailable/locked SQLite database, or failed SQL; logs successful ingest/cleanup summary and counts.
- **Service reliability and observability:** `pmacctd` runs as a systemd service with `Restart=on-failure` and logs to the system journal; cron/maintenance failures are logged with non-zero exit codes. Apply/verify performs a health check confirming `pmacctd` is active/enabled, the SQLite schema is present and writable, and the cron entry is installed; failures are surfaced clearly rather than silently ignored.
- The module renders and installs `pmacctd` configuration, the maintenance script, and its cron entry; applies changes transactionally on the host; restarts/reloads `pmacctd` as needed; verifies the service and SQLite schema; and records applied state for outputs.
- Applying the module again with unchanged inputs and no drift is idempotent and makes no destructive host changes.
- Preflight validates required host capabilities and inputs without modifying the host, and failures leave the host unchanged.

## Input Variables

| Variable | Type | Required | Default | Description |
|---|---|---|---|---|
| `interface` | string | no | `enp3s0` | Network interface monitored by `pmacctd` |
| `peer_port` | number | no | `51414` | Destination TCP port used in the SYN-attempt BPF filter (`1..65535`) |
| `sqlite_db_path` | string | no | `/var/lib/pmacct/peers.db` | Local SQLite database path |
| `retention_hours` | number | no | `168` | Hours to retain peer rows before cleanup (`1..8760`); default is one week |
| `cleanup_schedule` | string | no | `15 * * * *` | Valid five-field cron schedule for maintenance/cleanup |
| `pmacctd_config_path` | string | no | `/etc/pmacct/pmacctd.conf` | Path to the rendered `pmacctd` configuration file |

The BPF filter is derived from `peer_port` and is not a free-form variable, preventing invalid or unsafe filter overrides.

## Outputs

| Output | Type | Description |
|---|---|---|
| `pmacctd_config_path` | string | Path to the managed `pmacctd` configuration |
| `sqlite_db_path` | string | Path to the SQLite database |
| `maintenance_script_path` | string | Path to the cleanup/count maintenance script |
| `cron_file_path` | string | Path to the managed cron file |
| `cleanup_schedule` | string | Applied cron schedule |
| `retention_hours` | number | Applied retention period in hours |
| `pmacctd_service_enabled` | bool | Whether the `pmacctd` service is enabled |
| `host_changes_applied` | bool | Whether enabled host changes applied and verified successfully |
| `managed_files` | list(string) | Persistent files managed by the module |

Live unique-IP counts are obtained through the maintenance utility/query interface rather than Terraform outputs, so Terraform state reflects configuration and application status rather than continuously changing traffic data.

## Security Requirements

- **Local-only storage (profile A):** SQLite database and generated files remain local to the host; no network database listener or remote exposure is created.
- **Restricted file permissions:** the SQLite database and module-owned host files use restrictive ownership/permissions (`0600`/`0640` where applicable); directories are not world-writable.
- **Least privilege:** `pmacctd` runs as a systemd service with only the privileges/capabilities required for packet capture; no unnecessary root shell services.
- **Input validation:** interface name, port, paths, retention range, and cron schedule are validated to prevent path traversal, option injection, or malformed host configuration.
- **No hardcoded secrets:** no credentials or secrets are embedded in Terraform, templates, scripts, or logs.
- **No interference with Transmission:** the module does not modify the Transmission container, its `settings.json`, or existing traffic-shaping configuration; it only observes matching SYNs on the configured interface.
- **Metadata ownership:** generated host files carry the project metadata header required by the project standards.

## Configuration Constraints

- Single `prod` host, on-prem / bare metal; no cloud provider resources.
- Host prerequisites: `pmacctd` with SQLite output support, `sqlite3`, cron, and a systemd-managed host environment must already be installed; preflight checks them read-only and fails with actionable errors if missing. Installing/upgrading OS packages is out of scope.
- The configured interface must exist and be administratively up; the module must not disrupt unrelated host services or existing nftables rules.
- The BPF filter is fixed to the configured `peer_port` and the exact SYN-without-ACK semantics; established connections and non-SYN traffic are not recorded.
- With one `last_seen` per IP, counts represent unique IPs whose latest attempt falls within the requested rolling window ending at query time; arbitrary historical interval queries beyond `retention_hours` are not available.
- Rows older than `retention_hours` are removed by scheduled cleanup; queries for a window longer than `retention_hours` cannot be complete.
- `pmacctd` must be configured with a bounded refresh/history interval, and ingest must process only finalized/closed raw rows (for example rows from completed time bins or older than a grace period exceeding the pmacct refresh interval) so the maintenance transaction never deletes a row that `pmacctd` may still update.
- Raw pmacct rows are deleted only after a successful transactional upsert into `peers`; raw-row deletion must target only the specific processed rows (by `rowid`/key), never an unfiltered table wipe.
- Concurrent SQLite access from `pmacctd` and the maintenance script must be safe using WAL mode, a bounded `busy_timeout`, and short write transactions.
- `pmacctd` systemd service uses `Restart=on-failure`; maintenance/cron failures emit clear stderr/journal logs and non-zero exit codes; apply verification checks service activity, SQLite schema/writability, and cron installation.
- The maintenance script defines the CLI contract (`maintain`, `count --window ... [--json]`, non-zero failures) so counts can be consumed by scripts without parsing free-form logs.
- `pmacctd` configuration, cron installation, and service management must be idempotent and support safe rollback on apply failure.

## Acceptance Criteria

- [ ] Module can be applied with defaults to monitor `enp3s0` TCP port `51414` and write to SQLite.
- [ ] BPF filter captures only TCP SYN packets to port `51414` without ACK, per the specified filter.
- [ ] `pmacctd` writes standard accounting rows to SQLite; the maintenance script transactionally aggregates raw rows into `peers`, deletes only successfully processed raw rows, and leaves no loss or duplication on failure.
- [ ] `peers` table has `ip` primary key and `last_seen`; duplicate source IPs update `last_seen` monotonically without creating duplicate rows.
- [ ] Raw ingestion ignores still-open `pmacctd` time bins/grace period, and SQLite WAL/busy timeout allows safe concurrent `pmacctd` and maintenance access.
- [ ] Count queries return unique IP counts for rolling 1-hour, 1-day, and 1-week windows when those ranges are within retention, using the documented `count --window ... [--json]` CLI contract.
- [ ] Scheduled maintenance ingests raw data, deletes `peers` older than `retention_hours`, runs counts, and executes via the configured cron schedule.
- [ ] `pmacctd` systemd service uses `Restart=on-failure`; maintenance failures return non-zero and log clear errors; apply verification confirms service activity, SQLite schema/writability, and cron installation.
- [ ] All required metadata headers and security permissions are applied.
- [ ] Preflight and apply errors are clear; unsupported paths, invalid inputs, missing prerequisites, or service failures are surfaced without silent partial state.
- [ ] Re-applying unchanged configuration is idempotent.
- [ ] No hardcoded secrets and no changes to Transmission `settings.json` or existing traffic shaping.

## Out of Scope

- Installing or upgrading `pmacct`, SQLite, cron, or other OS packages.
- Deep packet inspection, payload capture, or recording non-SYN/established traffic.
- Blocking peers, firewall changes, traffic shaping, or Transmission configuration changes.
- Historical event history or arbitrary past interval queries beyond the single `last_seen` row per IP and `retention_hours`.
- Grafana/InfluxDB dashboards, alerting, or remote database backends.
- Multiple hosts, high-availability, or multi-environment deployment.
