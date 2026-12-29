# pmacct Terraform Module

Terraform module that installs and configures `pmacctd` on the on-premises Docker host to observe Transmission peer connection attempts (TCP SYN to destination port `51414` on `enp4s0`) and maintain a deduplicated local SQLite store of source IPs with their latest `last_seen` timestamp.

The module renders all host artifacts, applies them transactionally through a staged host-apply orchestrator, verifies the running service and database schema, schedules a maintenance script that aggregates `pmacctd` raw rows into `peers`, prunes expired entries, reports unique-IP counts, and exports hourly peer IPs to `/tmp/ips.txt`, and schedules a lock-protected `nmap` port scanner that records open TCP ports per peer IP in a SQLite `ports` table. It also installs a manually invoked, lock-protected SSH reconnaissance utility that runs `nmap` NSE `ssh-auth-methods`, records SSH version and password-capable targets in SQLite `targets`, and removes unreachable hosts from `ports` and `targets`. A small manually invoked targets-selection CLI reads `targets` read-only and atomically exports IPs for a chosen port to a file.

## How It Works

- `pmacctd` listens on `var.interface` (`enp4s0`) with the BPF filter:
  ```text
  tcp and dst port <peer_port> and tcp[tcpflags] & tcp-syn != 0 and tcp[tcpflags] & tcp-ack == 0
  ```
- Captured packets are aggregated by `src_host` and written by `pmacctd` to the standard SQLite accounting table `acct` (`sql_table_version: 1`, `sql_history: 1m`, `sql_refresh_time: 60`, `timestamps_since_epoch: true`). The rendered config sets `sql_optimize_clauses: true` so `pmacctd` generates SQL only for the configured primitives instead of all default L2/VLAN columns, which are not present in the minimal `acct` schema (without it, recent pmacct builds can log `no such column: vlan_in` and insert no rows).
- The maintenance utility contains the transactional raw-to-target ingest:
  1. selects closed raw `acct` rows older than a 120-second grace period (older than the active pmacct time bin);
  2. aggregates by source IP and upserts into `peers(ip PRIMARY KEY, last_seen)` with monotonic `last_seen = MAX(existing, new)`;
  3. deletes only the raw rows that were processed, all inside one `BEGIN IMMEDIATE` SQLite transaction with WAL mode and `busy_timeout`;
  4. deletes `peers` older than `retention_hours`;
  5. reports rolling unique-IP counts for 1 hour, 1 day, and 1 week.
- A cron entry (default `15 * * * *`, hourly) runs as root on the same line, logging every command's output/errors through `/usr/bin/logger -t pmacct-peer-maintenance`:
  1. `pmacct-peer-maintenance maintain`;
  2. `pmacct-peer-maintenance export --window 1h --output /tmp/ips.txt`;
  3. `/usr/local/sbin/pmacct-port-scan`.
- The port scanner maintains a PID lock at `/tmp/pmacct-port-scan.lock`, rotates `/tmp/ips_pending.txt` to `/tmp/ips_checked.txt`, replaces `/tmp/ips_pending.txt` with the fresh `/tmp/ips.txt` export, runs `nmap` against the configured `scan_ports`, parses open TCP ports from grepable output, and upserts `(ip, port, checked_at)` rows into SQLite `ports`.
- The manual SSH scan utility `/usr/local/sbin/pmacct-ssh-scan` (not scheduled by cron) locks `/tmp/pmacct-ssh-scan.lock`, extracts IPs from `ports WHERE port = 22` to `/tmp/ips_22.txt`, runs `nmap -Pn -n -p22 -sV --script ssh-auth-methods --script-args="ssh.user=andrei" --host-timeout 120s --script-timeout 60s -iL /tmp/ips_22.txt -oX /tmp/ips_22.xml`, and delegates XML parsing/persistence to `/usr/local/sbin/pmacct-ssh-scan-parse`.
- The manual targets-selection utility `/usr/local/sbin/pmacct-targets-select` (not scheduled by cron) reads SQLite `targets` read-only for a requested port (default `22`) and atomically writes matching IPs, one per line, to an output file (default `/tmp/targets.txt`).
- `pmacctd` runs as a module-owned `pmacctd.service` with `Restart=on-failure`, minimal `CAP_NET_RAW` capabilities, systemd hardening, and journald logging.
- Preflight, apply, rollback, and destroy are implemented in `/var/lib/pmacct/rendered/host-apply.sh`. Preflight is read-only; apply snapshots prior module files/state, stops the running service while applying the SQLite schema (preventing pmacctd write-lock contention), and rolls back on failure; destroy removes module-owned files and stops/disables the module-owned service while preserving SQLite data.

### Managed Paths

| Purpose | Path |
|---|---|
| Staged rendered artifacts | `/var/lib/pmacct/rendered/` |
| SQLite database (default) | `/var/lib/pmacct/peers.db` |
| Runtime state | `/var/lib/pmacct/state.json` |
| Rollback snapshot | `/var/lib/pmacct/snapshot/` |
| `pmacctd` config (default) | `/etc/pmacct/pmacctd.conf` |
| Maintenance script | `/usr/local/sbin/pmacct-peer-maintenance` |
| Port scanner script | `/usr/local/sbin/pmacct-port-scan` |
| SSH scan utility (manual) | `/usr/local/sbin/pmacct-ssh-scan` |
| SSH scan parser helper | `/usr/local/sbin/pmacct-ssh-scan-parse` |
| Targets selection utility (manual) | `/usr/local/sbin/pmacct-targets-select` |
| Targets selection default output | `/tmp/targets.txt` |
| SSH scan lock file | `/tmp/pmacct-ssh-scan.lock` |
| SSH scan input/output | `/tmp/ips_22.txt`, `/tmp/ips_22.xml` |
| Port scanner lock file | `/tmp/pmacct-port-scan.lock` |
| Port scanner input/pending/checked lists | `/tmp/ips.txt`, `/tmp/ips_pending.txt`, `/tmp/ips_checked.txt` |
| Port scanner nmap output | `/tmp/nmap.out` |
| Cron file | `/etc/cron.d/pmacct-peer-maintenance` |
| Hourly IP export output | `/tmp/ips.txt` |
| Systemd unit | `/etc/systemd/system/pmacctd.service` |

## Port Scanning Workflow

This section describes the end-to-end path from an observed Transmission peer SYN to open TCP port observations and SSH capability classification. The workflow spans passive capture (`pmacctd`), hourly SQLite maintenance/export/scanning (cron), and a separate manual SSH reconnaissance pass.

### 1. Peer discovery: packet capture into `acct`

- `pmacctd` listens on `var.interface` (`enp4s0` by default) with the BPF filter:
  ```text
  tcp and dst port <peer_port> and tcp[tcpflags] & tcp-syn != 0 and tcp[tcpflags] & tcp-ack == 0
  ```
- Matching inbound TCP SYN attempts are aggregated by source IP into `sql_history: 1m` minute buckets and written by the SQLite plugin to the raw `acct` table (`sql_refresh_time: 60`, `timestamps_since_epoch: true`). `acct` is the first table where a peer IP appears; it is transient raw accounting data, not the durable peer list.
- `sql_optimize_clauses: true` limits generated SQL to configured primitives so `pmacctd` writes rows compatible with the minimal `acct` schema.

### Why maintenance waits 120 seconds for `acct` rows

`pmacctd` writes 1-minute history buckets (`sql_history: 1m`, `sql_history_roundoff: m`) and flushes/updates them on a 60-second refresh cycle (`sql_refresh_time: 60`). `stamp_inserted` marks the **start** of a bucket, not when the row becomes final: a bucket can still receive packets and be updated by `pmacctd` during its minute, and its final values can be written on the following 60-second refresh tick. A row can therefore remain active or be finalized up to roughly 120 seconds after its `stamp_inserted` timestamp.

For that reason, `pmacct-peer-maintenance maintain` selects only rows matching `stamp_inserted < now - 120` (a fixed 120-second grace period). This guarantees that maintenance processes only closed, finalized accounting buckets and does not delete or ingest a row while `pmacctd` may still update or insert it. Deleting an active row could lose accounting counts or race with an in-flight SQLite write. The 120 seconds is an ingest safety delay, not the scan schedule; it intentionally delays promotion of new raw rows into `peers`.

### 2. Hourly ingest, retention, export, and open-port scanning

The managed cron file `/etc/cron.d/pmacct-peer-maintenance` runs as root on `cleanup_schedule` (default `15 * * * *`, hourly). Its three commands execute in order, with each command's stdout/stderr piped to `/usr/bin/logger -t pmacct-peer-maintenance`:

1. **`pmacct-peer-maintenance maintain`** — in one `BEGIN IMMEDIATE` SQLite transaction (WAL, `busy_timeout`):
   - selects raw `acct` rows whose `stamp_inserted` is older than 120 seconds;
   - aggregates those rows by source IP and upserts `peers(ip, last_seen)` with monotonic `last_seen = MAX(existing, new)` using `COALESCE(stamp_updated, stamp_inserted)`;
   - deletes only the raw `acct` rows that were processed;
   - prunes `peers` whose `last_seen` is older than `retention_hours` (default `168` hours / one week);
   - reports counts for `raw_rows`, `raw_ips`, `peers_upserted`, `raw_deleted`, `peers_pruned`, and rolling `1h`/`1d`/`1w` unique-IP totals.
2. **`pmacct-peer-maintenance export --window 1h --output /tmp/ips.txt`** — writes the sorted, unique `peers.ip` values whose `last_seen` falls within the last hour to `/tmp/ips.txt` (root-owned `0600`, atomically renamed into place, one IP per line). This file is the candidate input for the port scanner.
3. **`pmacct-port-scan`** — acquires `/tmp/pmacct-port-scan.lock` (root-owned `0600`, active-PID collision exits `3`, stale locks removed), rotates `/tmp/ips_pending.txt` to `/tmp/ips_checked.txt`, replaces `/tmp/ips_pending.txt` with the fresh `/tmp/ips.txt` export, and scans pending IPs that are not present in `/tmp/ips_checked.txt`. Because `checked` holds the immediately preceding iteration's pending list, an IP appearing in both the current and previous hourly exports is excluded for that iteration; exclusion is against the preceding pending list, not a permanent seen-history. If the candidate list is empty after exclusion (or pending is empty), nmap is skipped and the scanner exits `0`; if `/tmp/ips.txt` is missing, it exits non-zero without scanning.
   - The scanner runs:
     ```bash
     nmap -Pn -p "$SCAN_PORTS" -d -n -iL /tmp/ips_pending.txt --excludefile /tmp/ips_checked.txt -T4 -oG /tmp/nmap.out
     ```
     `SCAN_PORTS` comes from `var.scan_ports` (default `22`, nmap `-p` syntax such as `22`, `22,80,443`, or `22,80-82,443`).
   - Grepable output is parsed for open TCP ports (`open/tcp`) only; closed, filtered, or non-open entries are ignored. Every open observation is upserted into SQLite in one `BEGIN IMMEDIATE` transaction with the current UTC epoch as `checked_at`:
     ```sql
     INSERT INTO ports(ip, port, checked_at) VALUES (<ip>, <port>, <timestamp>)
     ON CONFLICT(ip, port) DO UPDATE SET checked_at = excluded.checked_at;
     ```
   - The scanner only upserts observations; it does not delete rows when a port later closes. An IP is scanned on the next scheduled cron pass after it appears in `/tmp/ips.txt`, subject to the pending/checked exclusion above.

### 3. Manual SSH capability probing into `targets`

SSH probing is **manual only** and is never scheduled by cron. Run `/usr/local/sbin/pmacct-ssh-scan` as root (optionally with `-v`/`--verbose`); it writes concise counts only and never logs IP lists or XML content.

1. It acquires `/tmp/pmacct-ssh-scan.lock` using the same lock protocol as the port scanner.
2. It extracts distinct `ip` values from `ports WHERE port = 22` into `/tmp/ips_22.txt` (root-owned `0600`). If there are no port-22 rows, it writes an empty file, skips nmap, leaves the database unchanged, and exits `0`. To have port-22 candidates, the port scanner's `scan_ports` must include `22` (the default).
3. It runs:
   ```bash
   nmap -Pn -n -p22 -sV --script ssh-auth-methods --script-args="ssh.user=andrei" \
     --host-timeout 120s --script-timeout 60s \
     -iL /tmp/ips_22.txt -oX /tmp/ips_22.xml
   ```
   `-Pn` skips host-discovery probes and `-n` disables DNS resolution to speed up scans. Per-host and per-script timeouts bound unresponsive hosts. Timed-out or missing results are treated as unavailable.
4. `pmacct-ssh-scan-parse` parses the XML and considers a host **available** only when the host is `up`, TCP port 22 is `open`, and an `ssh-auth-methods` NSE result is present. It captures the port-22 service product and version (`product` + `version`, trimmed) and records the reported auth methods.
5. In one `BEGIN IMMEDIATE` transaction:
   - deletes all existing `targets` rows with `port = 22` and rebuilds the current port-22 target set;
   - deletes all rows for unavailable hosts from both `ports` and `targets`;
   - upserts `(ip, 22, version)` into `targets` only for available hosts whose methods include `password` (`ON CONFLICT(ip, port) DO UPDATE SET version = excluded.version`);
   - leaves reachable hosts without `password` in `ports` (but not `targets`) and preserves `acct`, `peers`, and unrelated rows.

`targets` stores only the current password-capable SSH host set from the most recent manual scan; it has no timestamp or auth-method column. Hosts not included in the port-22 probe (or hosts not in `ports`) are untouched.

### End-to-end flow

```text
TCP SYN to peer_port
        │
        ▼  pmacctd BPF capture, 1m buckets, 60s refresh
      acct  (raw, transient)
        │
        ▼  stamp_inserted older than 120s; next cron `maintain`
      peers (ip, last_seen; pruned after retention_hours)
        │
        ▼  same cron run: export --window 1h --output /tmp/ips.txt
   /tmp/ips.txt
        │
        ▼  same cron run: pmacct-port-scan rotation/exclusion + nmap
      ports (ip, port, checked_at) ── port = 22 ──▶ manual pmacct-ssh-scan
                                                          │ nmap -Pn -n -p22 -sV + ssh-auth-methods
                                                          ▼
                                                       targets (password-capable SSH hosts)
```

### Timing and configuration controls

| Stage | Trigger | Timing and controls |
|---|---|---|
| Raw capture | `pmacctd.service` running | Continuous capture; rows written on the 60-second SQLite refresh in 1-minute buckets (fixed template settings) |
| Raw-to-peer ingest | `maintain` via cron | Only `acct` rows older than 120 seconds are eligible; first promoted at the next `maintain` run. `retention_hours` controls peer pruning. |
| Hourly export | `export` via cron | Runs immediately after `maintain`; exports peers with `last_seen` within 1 hour to `/tmp/ips.txt` |
| Open-port scan | `pmacct-port-scan` via cron | Same cron run after export, on `cleanup_schedule`; scans current pending IPs excluding the previous iteration's pending list; `scan_ports` selects nmap ports |
| Capability probe | Manual `pmacct-ssh-scan` | Not scheduled; probes `ports` entries on port 22, with 120s host timeout / 60s script timeout |

Because the default cron cadence is hourly, a newly observed peer becomes eligible for ingest at least 120 seconds after its minute bucket starts, then enters `peers`, is exported, and is considered for port scanning on the next scheduled cron pass (same pass when `maintain`, export, and scan all succeed). SSH capability probing happens only when an operator runs `pmacct-ssh-scan`; it is not automatic.

## Usage

```hcl
module "pmacct" {
  source = "./modules/pmacct"

  interface           = "enp4s0"
  peer_port           = 51414
  sqlite_db_path      = "/var/lib/pmacct/peers.db"
  retention_hours     = 168
  cleanup_schedule    = "15 * * * *"
  pmacctd_config_path = "/etc/pmacct/pmacctd-peer.conf"
  scan_ports          = "22,80,443"
}
```

All inputs have defaults matching the specification, so the module can be applied with an empty configuration:

```hcl
module "pmacct" {
  source = "./modules/pmacct"
}
```

> **Existing config path:** preflight refuses to overwrite an existing file at `pmacctd_config_path` unless it carries the module ownership metadata. If the distribution package already provides `/etc/pmacct/pmacctd.conf`, either move it aside before applying or choose a dedicated path such as `/etc/pmacct/pmacctd-peer.conf`.

## Inputs

| Name | Type | Required | Default | Description |
|---|---|---|---|---|
| `interface` | `string` | no | `enp4s0` | Network interface monitored by `pmacctd` |
| `peer_port` | `number` | no | `51414` | Destination TCP port used in the SYN-attempt BPF filter (`1..65535`) |
| `sqlite_db_path` | `string` | no | `/var/lib/pmacct/peers.db` | Absolute local SQLite database path |
| `retention_hours` | `number` | no | `168` | Hours to retain peer rows before cleanup (`1..8760`) |
| `cleanup_schedule` | `string` | no | `15 * * * *` | Five-field cron schedule for maintenance, export, and port scanning |
| `pmacctd_config_path` | `string` | no | `/etc/pmacct/pmacctd.conf` | Absolute path for rendered `pmacctd` config |
| `scan_ports` | `string` | no | `22` | Port specification passed to `nmap -p`; accepts nmap syntax such as `22`, `22,80,443`, `8000-8100`, or `22,80-82,443`. No validation is applied; the operator is responsible for valid nmap syntax. |

The BPF filter is derived from `peer_port` and is not a free-form input.

## Outputs

| Name | Description |
|---|---|
| `pmacctd_config_path` | Path to the managed `pmacctd` configuration file |
| `sqlite_db_path` | Path to the local SQLite database |
| `maintenance_script_path` | Path to the maintenance/cleanup/count/export script |
| `cron_file_path` | Path to the managed cron file |
| `cleanup_schedule` | Applied five-field cron schedule |
| `retention_hours` | Applied retention period in hours |
| `pmacctd_service_enabled` | Whether the `pmacctd` systemd service is enabled |
| `host_changes_applied` | Whether host changes applied and verified successfully |
| `managed_files` | Persistent module-managed configuration/script/helper/cron/unit files (including `/usr/local/sbin/pmacct-port-scan`, `/usr/local/sbin/pmacct-ssh-scan`, `/usr/local/sbin/pmacct-ssh-scan-parse`, and `/usr/local/sbin/pmacct-targets-select`) |

Live unique-IP counts and port results are queried through SQLite/maintenance CLI rather than Terraform outputs.

## Maintenance CLI

The installed script is `/usr/local/sbin/pmacct-peer-maintenance` (also exposed as `maintenance_script_path`):

```bash
# Cron/default action: ingest closed raw rows, prune old peers, print 1h/1d/1w counts
sudo /usr/local/sbin/pmacct-peer-maintenance maintain

# Count unique IPs for a rolling window
sudo /usr/local/sbin/pmacct-peer-maintenance count --window 1h
sudo /usr/local/sbin/pmacct-peer-maintenance count --window 1d
sudo /usr/local/sbin/pmacct-peer-maintenance count --window 1w
sudo /usr/local/sbin/pmacct-peer-maintenance count --window 24
sudo /usr/local/sbin/pmacct-peer-maintenance count --window 1d --json
# {"window_hours":24,"unique_ips":123}

# Export unique IPs for a rolling window to a plain text file (one IP per line)
sudo /usr/local/sbin/pmacct-peer-maintenance export --window 1h --output /var/lib/pmacct/peers-1h.txt
sudo /usr/local/sbin/pmacct-peer-maintenance export --window 1d --output=/var/lib/pmacct/peers-1d.txt
# export: window_hours=24 exported_ips=123 output=/var/lib/pmacct/peers-1d.txt

# Verbose diagnostics on stderr (never IP lists or secrets)
sudo /usr/local/sbin/pmacct-peer-maintenance maintain --verbose
sudo /usr/local/sbin/pmacct-peer-maintenance count --window 1h -v 2>&1 | /usr/bin/logger -t pmacct-peer-maintenance

# Help and accepted parameters/examples
/usr/local/sbin/pmacct-peer-maintenance --help
```

Notes:

- Every generated script accepts `-v`/`--verbose` (extra diagnostic messages on stderr) and `-h`/`--help` (side-effect-free usage with allowed parameters and examples). Unknown options/arguments print usage to stderr and exit `2`.
- The cron entry pipes output through `/usr/bin/logger -t pmacct-peer-maintenance`, so any manual invocation with `-v 2>&1 | /usr/bin/logger -t pmacct-peer-maintenance` reaches the system journal. Default non-verbose cron output remains concise and `count --json` stays valid JSON.
- `--window` accepts `1h`, `1d`, `1w`, or a positive integer number of hours (`1..8760`).
- Counts and exports represent unique IPs whose latest attempt (`last_seen`) is within the rolling window ending at query time. Queries for windows longer than `retention_hours` cannot be complete.
- `export` writes one IP per line, sorted by IP, with no duplicates; an empty window writes an empty file. The file is created atomically via a restrictive `0600` temporary file in the destination directory and renamed into place, so a failed export leaves any existing target intact.
- `--output` must not be a directory or symlink, must have an existing writable parent directory, and must not resolve to the SQLite database path.
- Invalid arguments, missing/unwritable databases or output directories, lock timeouts, and SQL failures print a stderr error and return a non-zero exit code.
- The cron entry automatically runs `export --window 1h --output /tmp/ips.txt` after `maintain`, so `/tmp/ips.txt` is refreshed hourly with root-owned `0600` permissions, one IP per line.
- `maintain` processes only raw rows older than 120 seconds so it does not delete rows from the still-open `pmacctd` 1-minute history bin.

## Port Scanner

The installed scanner is `/usr/local/sbin/pmacct-port-scan` (executed by cron after the hourly export):

- Acquires `/tmp/pmacct-port-scan.lock` atomically with no-clobber semantics, root-owned mode `0600`, containing its own PID. If an existing lock names an active process, the scanner exits with code `3` without touching other files. A stale/invalid/inactive PID lock is removed as stale. The lock is removed on normal and error exits.
- Rejects symlinks and non-regular files for the lock and `/tmp/ips.txt`, `/tmp/ips_pending.txt`, `/tmp/ips_checked.txt`, `/tmp/nmap.out`. Rotated lists and nmap output are root-owned mode `0600`.
- Rotation and edge cases:
  - copies `/tmp/ips_pending.txt` to `/tmp/ips_checked.txt` (overwrite), preserving the previous iteration as the exclusion list; if pending is missing, creates an empty checked list;
  - copies `/tmp/ips.txt` to `/tmp/ips_pending.txt` (overwrite); if `/tmp/ips.txt` is missing, exits non-zero after releasing the lock without scanning;
  - if pending is empty or no IP remains after excluding `/tmp/ips_checked.txt`, skips nmap and exits `0`.
- Runs:
  ```bash
  sudo nmap -Pn -p "$SCAN_PORTS" -d -n -iL /tmp/ips_pending.txt --excludefile /tmp/ips_checked.txt -T4 -oG /tmp/nmap.out
  ```
  `scan_ports` is not validated by the module; comment examples in the script document valid nmap `-p` syntax.
- Parses grepable `/tmp/nmap.out` lines matching `Host: <IP> ()  Ports: ...`, extracts every `<PORT>/open/tcp/...` entry, ignores closed/filtered/non-open entries, and validates extracted hosts/ports before generating SQL.
- Upserts all results in a single `BEGIN IMMEDIATE` SQLite transaction with `busy_timeout=5000`:
  ```sql
  INSERT INTO ports(ip, port, checked_at) VALUES (<ip>, <port>, <timestamp>)
  ON CONFLICT(ip, port) DO UPDATE SET checked_at = excluded.checked_at;
  ```
  Existing `acct` and `peers` rows are preserved. Empty open-port results still exit `0`.
- Logs only concise summaries/errors (for example `port-scan: scanned_hosts=N open_ports=N upserted=N`), never the IP list; cron forwards scanner output through `logger -t pmacct-peer-maintenance`.
- Usage and verbose diagnostics:
  ```bash
  sudo /usr/local/sbin/pmacct-port-scan
  sudo /usr/local/sbin/pmacct-port-scan -v
  sudo /usr/local/sbin/pmacct-port-scan --verbose 2>&1 | /usr/bin/logger -t pmacct-peer-maintenance
  /usr/local/sbin/pmacct-port-scan --help
  ```
  `-v`/`--verbose` adds stderr diagnostics for lock, rotation, `nmap`, and SQLite stages; `-h`/`--help` prints allowed parameters and examples without side effects.

The SQLite schema includes:

```sql
CREATE TABLE IF NOT EXISTS ports (
    ip TEXT NOT NULL,
    port INTEGER NOT NULL,
    checked_at INTEGER NOT NULL,
    PRIMARY KEY (ip, port)
);

CREATE TABLE IF NOT EXISTS targets (
    ip TEXT NOT NULL,
    port INTEGER NOT NULL,
    version TEXT NOT NULL,
    PRIMARY KEY (ip, port)
);
```

## Manual SSH Scan Utility

The installed utility is `/usr/local/sbin/pmacct-ssh-scan` with parser helper `/usr/local/sbin/pmacct-ssh-scan-parse`. It is manual only and is not referenced by cron:

```bash
sudo /usr/local/sbin/pmacct-ssh-scan
```

- Requires root, `sqlite3`, `nmap`, `python3` (standard library only), and standard shell utilities. Host apply preflight verifies `python3` and `nmap`.
- Lock protocol on `/tmp/pmacct-ssh-scan.lock` matches the port scanner: symlink/non-regular locks are rejected; an existing lock naming an active PID exits with code `3` without modifying files or the database; invalid/inactive/stale locks are removed; the new lock is acquired atomically with no-clobber semantics, root-owned mode `0600`; the lock is removed on normal and error exits.
- Extracts unique IPs from `SELECT DISTINCT ip FROM ports WHERE port = 22 ORDER BY ip` into `/tmp/ips_22.txt` (root-owned `0600`, symlink/non-regular rejected, written atomically). If no port-22 rows exist, an empty `/tmp/ips_22.txt` is created, `nmap` is skipped, the database is unchanged, and the utility exits `0`.
- Runs:
  ```bash
  nmap -Pn -n -p22 -sV --script ssh-auth-methods --script-args="ssh.user=andrei" --host-timeout 120s --script-timeout 60s -iL /tmp/ips_22.txt -oX /tmp/ips_22.xml
  ```
  `-Pn` treats all listed targets as up and skips host-discovery probes, while `-n` disables reverse-DNS resolution. `/tmp/ips_22.xml` is pre-created/validated as root-owned `0600` and symlink/non-regular paths are rejected. Nmap failure leaves the database unchanged.
- `nmap` has native per-host (`--host-timeout 120s`) and NSE per-script (`--script-timeout 60s`) limits so an unresponsive host or hung `ssh-auth-methods` probe cannot block the scan indefinitely. A timed-out host lacks the required `up` + open-port-22 + `ssh-auth-methods` result and is treated as unavailable by the parser (removed from `ports`/`targets`, not added to `targets`).
- The Python helper parses the XML with `xml.etree.ElementTree`: host status, open TCP port 22, `service` `product` + `version` (trimmed, empty if unknown), and all `ssh-auth-methods` `<table>`/`<elem>` methods. A host is available only when it is `up`, port 22 is `open`, and an `ssh-auth-methods` result is present; otherwise it is unavailable.
- In one `BEGIN IMMEDIATE` SQLite transaction with `busy_timeout=5000`:
  1. deletes all `targets` rows with `port = 22`;
  2. deletes all rows for unavailable IPs from both `ports` and `targets`;
  3. upserts `(ip, 22, version)` into `targets` only for available hosts whose methods include `password` (`ON CONFLICT(ip, port) DO UPDATE SET version = excluded.version`);
  4. leaves `ports` rows for reachable hosts without `password` intact and preserves `acct`, `peers`, and unrelated rows.
- `targets` stores only current password-capable hosts at completion and has no timestamp or `auth_methods` column. Malformed XML/parse/SQLite failures roll back the transaction and leave the database unchanged.
- Logs only concise counts/status or errors (for example `ssh-scan: scanned_targets=N available=N password_targets=N unavailable_removed=N`), never IP lists or XML content.
- Usage and verbose diagnostics:
  ```bash
  sudo /usr/local/sbin/pmacct-ssh-scan
  sudo /usr/local/sbin/pmacct-ssh-scan -v
  sudo /usr/local/sbin/pmacct-ssh-scan --verbose 2>&1 | /usr/bin/logger -t pmacct-peer-maintenance
  /usr/local/sbin/pmacct-ssh-scan --help

  # Parser helper direct usage (normally invoked by pmacct-ssh-scan)
  sudo /usr/local/sbin/pmacct-ssh-scan-parse --help
  sudo /usr/local/sbin/pmacct-ssh-scan-parse \
    --xml /tmp/ips_22.xml --targets /tmp/ips_22.txt --db /var/lib/pmacct/peers.db --verbose
  ```
  `-v`/`--verbose` enables stderr diagnostics for lock, extraction, scan, and parser/transaction stages; when the orchestrator runs with `--verbose`, it also passes `--verbose` to the parser. `-h`/`--help` is side-effect free and exits `0`.

## Targets Selection Utility

The installed utility is `/usr/local/sbin/pmacct-targets-select` (manual only, not referenced by cron):

```bash
# Select targets for the default port 22 into the default output /tmp/targets.txt
/usr/local/sbin/pmacct-targets-select
# targets: port=22 count=N output=/tmp/targets.txt

# Select targets for a specific port and output path
/usr/local/sbin/pmacct-targets-select --port 80 -o /tmp/targets-80.txt
/usr/local/sbin/pmacct-targets-select --port=22 --output=/tmp/targets.txt

# Verbose diagnostics on stderr (never prints selected IP lists)
/usr/local/sbin/pmacct-targets-select -v --port 22 -o /tmp/targets.txt

# Side-effect-free usage/help
/usr/local/sbin/pmacct-targets-select --help
```

- **Options and defaults**: `--port PORT` (integer `1..65535`, default `22`); `-o PATH` / `--output PATH` (default `/tmp/targets.txt`); `-v`/`--verbose`; `-h`/`--help`. `--port=PORT` and `--output=PATH` forms are also accepted. Unknown options, missing option values, invalid port values, and unexpected positional arguments print an error and exit `2`. Runtime failures (database, table, query, output path/permissions) exit `1`; help and success exit `0`.
- **Data behavior**: queries `targets` read-only with `SELECT ip FROM targets WHERE port = <validated integer>` and writes one IP per line without an ordering guarantee. No rows matching the port produces an empty output file and exit `0`; existing `acct`, `peers`, `ports`, and `targets` rows are never modified.
- **Atomic output**: writes a `0600` temporary file in the output destination directory and renames it into place with `mv -f`. An existing regular file is replaced atomically; on failure an existing output file is left untouched and temporary files are cleaned up.
- **Output path safety**: rejects an output path that is a symlink (including dangling), directory, or non-regular file; rejects missing, non-writable, or non-searchable parent directories; and rejects paths resolving to the SQLite database path (including via a symlinked directory). The default `/tmp/targets.txt` is runtime output and is not tracked in Terraform state or removed by destroy.
- **Privileges**: the utility does not require root. Access is governed by filesystem permissions: the caller must be able to read the SQLite database and write the output directory. Because host apply creates the database root-owned `0600`, non-root invocations fail with a clear permission error unless read access is granted separately.
- **Logging**: success prints the concise stdout status line `targets: port=<PORT> count=<N> output=<PATH>`; `-v`/`--verbose` adds diagnostics to stderr only. Neither mode logs selected IP addresses or database row contents.
- **Lifecycle integration**: rendered to `/var/lib/pmacct/rendered/pmacct-targets-select`, installed/verified/snapshotted/rolled back/removed by `host-apply.sh` (ownership, executable mode, and `bash -n` syntax check), included in `managed_files` and `apply_triggers`, and requires `sqlite3` plus standard coreutils.

## Host Apply CLI

The staged orchestrator is `/var/lib/pmacct/rendered/host-apply.sh`:

```bash
sudo /var/lib/pmacct/rendered/host-apply.sh preflight -v
sudo /var/lib/pmacct/rendered/host-apply.sh apply --verbose
sudo /var/lib/pmacct/rendered/host-apply.sh destroy -v
sudo /var/lib/pmacct/rendered/host-apply.sh apply --verbose 2>&1 | /usr/bin/logger -t pmacct-host-apply
sudo /var/lib/pmacct/rendered/host-apply.sh --help
```

- Accepts exactly one command (`preflight`, `apply`, or `destroy`) plus optional `-v`/`--verbose`; `-h`/`--help` is handled before the root check and makes no changes (use `sudo` because `/var/lib/pmacct/rendered/` is root-only).
- Unknown options/commands or missing/extra arguments print error and usage to stderr and exit `2`. Verbose logs cover validation, snapshot, install, schema bootstrap, verification, rollback, and destroy stages without exposing secrets.

## Requirements

| Component | Version / Constraint |
|---|---|
| Terraform | `>= 1.6, < 2.0` |
| `hashicorp/local` | `~> 2.5` |
| `hashicorp/null` | `~> 3.2` |
| Host prerequisites | `pmacctd` with SQLite support, `sqlite3`, `nmap`, `python3`, cron, systemd, `logger`, `ip`, and standard shell utilities (`awk`, `head`, `tr`, `mktemp`, `install`, `chown`, `chmod`, `mv`, `date`, `grep`, `sed`, `sudo`) |

OS package installation/upgrade is out of scope; preflight verifies prerequisites read-only and fails clearly if missing.

## Security

- Local-only SQLite storage; no network database listener.
- Restrictive file permissions (`0600` database, root-owned module files/directories, no world-writable module paths, root-owned `0600` scanner `/tmp` files).
- The scanner rejects symlinks/non-regular files, acquires the lock atomically/no-clobber, and suppresses nmap's own verbose output. Default and `-v`/`--verbose` diagnostics emit only stages/paths/counts and errors to stderr; IP lists, XML content, and secrets are never logged.
- All generated scripts provide side-effect-free `-h`/`--help` with allowed parameters and examples; verbose logging is opt-in via `-v`/`--verbose` and writes to stderr so stdout/JSON contracts remain unchanged.
- The manual SSH scan utility applies the same lock/symlink/root-owned `0600` `/tmp` protections, uses parameterized SQLite statements in the Python helper, never emits IP lists in logs, and is not scheduled by cron.
- The targets-selection utility opens SQLite read-only, validates `--port` as a strict decimal integer `1..65535`, writes outputs atomically with mode `0600` from `umask 077` temporary files, rejects symlink/non-regular output paths and paths resolving to the database, and never logs selected IP lists or DB contents.
- `scan_ports` is intentionally passed to nmap without Terraform validation per documented waiver; operator is responsible for valid syntax.
- `pmacctd` runs under a hardened systemd unit with `Restart=on-failure`, `NoNewPrivileges=true`, minimal `CAP_NET_RAW` capabilities, `ProtectSystem=strict`, `ProtectHome=true`, `PrivateTmp=true`, and `ReadWritePaths` limited to the SQLite directory.
- Input paths, interface, port, retention range, and cron schedule are validated in Terraform and revalidated in shell preflight/apply.
- The module never reads or modifies `/opt/containers/transmission/data/settings.json`, the Transmission container, or existing traffic-shaping configuration.
- Generated host files carry the required `managed-by=terraform`, `environment=prod`, and `project=torrent-performance-optimization` metadata headers.

## Validation

Run from the repository root or module directory:

```bash
terraform fmt -check -recursive
terraform init -backend=false
terraform validate
terraform plan -input=false -out=/tmp/opencode/pmacct.tfplan
```

Use a non-`.tf` plan file path so Terraform does not load the binary plan as configuration. Template syntax can be checked after rendering with `bash -n` on `pmacct-peer-maintenance`, `pmacct-port-scan`, `pmacct-ssh-scan`, `pmacct-targets-select`, and `host-apply.sh`, Python syntax check on `pmacct-ssh-scan-parse`, `sh -n` on the cron file, and SQLite behavior plus scanner lock/rotation/parser/upsert, SSH lock/extraction/XML/parser/transaction, and targets-selection CLI/query/output-safety behavior can be tested with `sqlite3` and controlled temporary fixtures.
