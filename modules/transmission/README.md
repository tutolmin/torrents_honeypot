# Terraform Module: `transmission`

Terraform module that tunes a single on-premises Debian Docker host for a Portainer-managed Transmission daemon. It renders and applies host kernel/network tuning (sysctl, nftables, ethtool, tc, and static tc traffic shaping for Transmission peer egress), installs boot persistence for the runtime network settings, and produces **advisory** suggestions for Portainer: a Compose configuration suggestion and a Transmission daemon `settings.json` suggestion.

The Transmission container and its `/opt/containers/transmission/data/settings.json` remain owned by Portainer. This module never creates, reads, updates, restarts, or removes the container or its `settings.json`; it does not apply the Compose suggestion or merge the daemon settings suggestion. RPC credentials and password hashes never enter Terraform state or outputs.

## Requirements

| Name | Version |
|------|---------|
| Terraform | `>= 1.6, < 2.0` |
| `hashicorp/local` | `~> 2.5` |
| `hashicorp/null` | `~> 3.2` |

The module declares no `provider` or `backend` blocks; the live root configuration supplies them. There are no Docker-provider or cloud-provider dependencies.

Host prerequisites for applying changes:

- Run Terraform as root (or with privilege escalation) directly on the target host.
- Linux tools already installed by the operator: `systemctl`, `sysctl`, `nft`, `ethtool`, `tc`, `ip`, and `jq` (used by preflight to validate the rendered settings suggestion JSON when enabled).
- The configured network interface exists and is administratively up.
- When traffic shaping is enabled (the default), the running kernel provides the standard in-tree tc modules `sch_prio`, `sch_htb`, `sch_tbf`, `cls_flow`, and `cls_u32`; preflight verifies this read-only before changing the host.
- `/etc/systemd/system` and `/etc/nftables.d` paths are writable by root.

## Usage

```hcl
module "transmission" {
  source = "./modules/transmission"

  # All inputs have defaults; interface is the most commonly overridden value.
  interface = "enp4s0"
}
```

Apply from the root configuration directory so the default relative `compose_suggestion_path` (`./rendered/transmission-compose.suggested.yml`) resolves inside that directory. Applying host changes requires root privileges.

## Scope and Architecture

| Concern | Behaviour |
|---------|-----------|
| **sysctl** | Renders the sysctl drop-in, installs it atomically, and applies it with `sysctl -p`. Persistence is provided by the existing `systemd-sysctl.service` loading `/etc/sysctl.d/*.conf`; no extra unit is created. |
| **nftables** | Renders a module-owned table (default `inet torrent_opt`) with peer-port TCP/UDP acceptance, RPC-port allow rules per source CIDR (IPv4/IPv6 rules generated separately), a default RPC drop, and optional per-source SYN rate limiting. Runtime updates replace only the module-owned table via an atomic `table` / `delete table` / table-definition preamble; the module never runs a full `nft -f /etc/nftables.conf` and never flushes the ruleset. |
| **nftables persistence** | Installs `/etc/systemd/system/nftables.service.d/10-torrent-opt.conf`, which appends `ExecStart=/usr/sbin/nft -f <nftables_file>` and orders `nftables.service` `Before=docker.service`. `/etc/nftables.conf` is left untouched. The module enables `nftables.service` (it does not start/restart it during apply/rollback). |
| **Docker coexistence** | Pre-apply snapshots and post-apply checks compare the complete stateless definitions (`nft -s list table`) of every non-module table, including chains and rules, not only table names. A mismatch fails the apply and triggers rollback. A pre-existing module table requires the module ownership marker `/var/lib/torrent-opt/table-owned`; otherwise preflight refuses to alter it. |
| **ethtool** | Preflights `ethtool -g/-k/-c` support, rejects features fixed to a conflicting value, resolves `"max"` ring sizes from the adapter's pre-set maximums, and only issues SET calls when the current value differs from the target. Requested feature changes are passed to `ethtool -K` in one call so the driver can resolve dependencies (for example scatter-gather before TSO/GSO). Adaptive RX/TX coalescing is applied and verified when the adapter reports `on`/`off`; when the adapter reports `n/a`, preflight and apply log a warning and leave coalescing unchanged. |
| **tc** | When traffic shaping is disabled, preflights qdisc availability and applies `tc qdisc replace dev <interface> root <tc_qdisc>` (default `fq_codel`). When `manage_traffic_shaping = true` (the default), the shaping hierarchy owns the root qdisc and plain `tc_qdisc` is not applied. |
| **Traffic shaping** | Installs a static two-stage tc hierarchy only for matching IPv4 TCP egress from source port `peer_port` on `interface`: root `prio` with a default unshaped band, a `u32` filter matching IPv4/TCP/source-port `peer_port` into band `1:2`, an HTB aggregate parent/class capped at `traffic_shaping_aggregate_rate_mbit`, a `cls_flow` filter hashing destination IPv4 into fixed `traffic_shaping_buckets` classes, and one bounded TBF leaf per bucket (`rate traffic_shaping_rate_kbit`, `burst traffic_shaping_burst_mb`, `limit 64kb`). Bucket class and TBF handles are emitted as explicit contiguous hexadecimal IDs (`2:100..2:4ff` for 1024 buckets) because `tc` parses handles as hexadecimal; apply verifies every `cls_flow` target in that range exists, along with the root hierarchy, filter, HTB cap, expected class/TBF counts, and effective TBF rate/burst/limit bytes. Preflight checks the required tc modules and scalar ranges without mutating the host. |
| **ethtool/tc/shaping persistence** | Installs root-owned `/usr/local/sbin/torrent-net-apply` and `/etc/systemd/system/torrent-net-apply.service` (oneshot, `RemainAfterExit=yes`), enabled, ordered after `network-online.target` (`Wants=` and `After=`) so boot startup waits for NetworkManager/interface activation, and bound/ordered to `sys-subsystem-net-devices-<interface>.device` so settings are reapplied at every boot and device reappearance. The script respects the `manage_ethtool`, `manage_tc`, and `manage_traffic_shaping` toggles. Shaping is applied only while the root-owned guard marker `/var/lib/torrent-opt/traffic-shaping-owned` exists, so boot/service runs cannot silently reinstall the shaper after an explicit disable or destroy. |
| **Compose suggestion** | Installs an advisory Compose file to `compose_suggestion_path` with metadata comments, recommended `network_mode`, container memory limits/reservation, relative CPU and block-I/O priorities, OOM-killer preference, `nofile` ulimits, and bounded `json-file` log rotation. It contains no `privileged` mode and no host PID setting, and preserves existing PUID/PGID configuration. Review and apply it in Portainer; it is never applied by Terraform. |
| **Daemon settings suggestion** | Installs an advisory JSON wrapper to `settings_suggestion_path` (default `./rendered/transmission-settings.suggested.json`) with structured metadata, `advisory_only: true`, `target_file` (`daemon_settings_file`, default `/opt/containers/transmission/data/settings.json`), manual-merge instructions, and `suggested_settings` containing only performance/consistency keys (`cache-size-mb`, `download-queue-size`, `peer-limit-global`, `peer-limit-per-torrent`, `peer-port`, `rpc-port`). The live `settings.json` is never read or modified; RPC/auth/security keys, paths, and unrelated values are excluded. Review `suggested_settings` and merge manually in Portainer. |
| **Transactional apply** | `null_resource.preflight` validates every enabled subsystem before any host change. `null_resource.apply` snapshots current runtime state and existing managed files into `/var/lib/torrent-opt/snapshot*`, optionally copies a timestamped backup to `/var/backups/torrent-opt/<timestamp>/`, preserves the recorded pre-shaper root qdisc for the guard marker, installs staged files atomically, applies and verifies each enabled subsystem, writes `/var/lib/torrent-opt/state.json` (including `traffic_shaping_applied` and the recorded pre-shaper root qdisc), and rolls back files and runtime state — including the previous root qdisc/shaper — on any failure. |
| **Disabling a subsystem** | Setting `manage_sysctl`, `manage_nftables`, `manage_ethtool`/`manage_tc`, `manage_traffic_shaping`, `render_compose_suggestion`, or `render_settings_suggestion` to `false` removes module-owned persistent artifacts on the next apply: the module-owned sysctl file, the module-owned nftables table and files plus the unit drop-in (and disables `nftables.service` without stopping it), the `torrent-net-apply` script/unit (stopping and disabling the unit) when ethtool, tc, and shaping are all disabled, and the module-owned advisory Compose or daemon settings suggestion files. Files without the module metadata (text header or JSON `metadata` object) are left untouched. Disabling traffic shaping removes the guard marker and shaping hierarchy, reapplies `tc_qdisc` if `manage_tc` remains enabled, and otherwise restores the recorded pre-shaper root qdisc (or deletes the shaper root when no prior root was recorded). Other already-applied sysctl, ethtool, and plain tc runtime values are not restored to pre-module values; they remain in effect until reboot or manual change. |
| **Destroy cleanup** | `null_resource.destroy_traffic_shaping` runs the staged orchestrator's idempotent `destroy` subcommand at Terraform destroy time. As root it removes the module guard marker and shaper hierarchy and restores the recorded pre-shaper root qdisc, then updates the runtime state JSON flags. It does not delete unrelated host files, Docker rules, or daemon settings. |
| **Idempotency** | Rendered artifacts are staged by `local_file` resources under `/var/lib/torrent-opt/rendered/` and hashed into `null_resource` triggers. Re-applying with unchanged inputs and no drift performs no destructive host changes. |

The orchestrator is staged at `/var/lib/torrent-opt/rendered/torrent-host-apply.sh` and can also be invoked manually as root:

```bash
sudo /var/lib/torrent-opt/rendered/torrent-host-apply.sh preflight
sudo /var/lib/torrent-opt/rendered/torrent-host-apply.sh apply
sudo /var/lib/torrent-opt/rendered/torrent-host-apply.sh rollback
sudo /var/lib/torrent-opt/rendered/torrent-host-apply.sh destroy
```

Both generated client scripts (`/usr/local/sbin/torrent-net-apply` and `/var/lib/torrent-opt/rendered/torrent-host-apply.sh`) support opt-in diagnostics and help:

- `-h`/`--help` prints purpose, allowed commands/parameters, behavior, examples, and journal capture notes to stdout and exits `0` without side effects or root checks.
- `-v`/`--verbose` emits extra `DEBUG:` diagnostics to stderr only; default output and exit codes are unchanged. Verbose output contains stage/path/configuration/count information only, never secrets, RPC credentials, or daemon settings file contents.
- Unknown options/arguments, or a missing/extra `torrent-host-apply.sh` command, print an error and usage to stderr and exit `2`.
- `torrent-net-apply.service` continues to invoke `/usr/local/sbin/torrent-net-apply` without arguments; pass `-v`/`--verbose` only for manual or diagnostic runs.
- Capture verbose diagnostics in the system journal when needed:

```bash
sudo /usr/local/sbin/torrent-net-apply --verbose 2>&1 | /usr/bin/logger -t torrent-net-apply
sudo /var/lib/torrent-opt/rendered/torrent-host-apply.sh preflight --verbose 2>&1 | /usr/bin/logger -t torrent-host-apply
```

Every generated text host file carries a metadata header comment:

```text
# managed-by=terraform environment=prod project=torrent-performance-optimization
```

The advisory daemon settings suggestion is JSON, which does not permit comments; it carries the equivalent structured metadata object (`"managed-by": "terraform"`, `"environment": "prod"`, `"project": "torrent-performance-optimization"`), which the orchestrator also recognizes for ownership and cleanup checks.

### Traffic shaping behavior and limitations

- **Matched traffic:** IPv4 TCP egress on `interface` whose TCP source port is `peer_port` (default `51414`). All other traffic — including non-Transmission traffic, IPv6, UDP, and outbound-initiated Transmission connections that use ephemeral source ports — is left in the `prio` default band and is not shaped. This matches the specified peer-listener source port and does not affect Docker or management traffic.
- **Fixed hash buckets:** Destination IPv4 addresses are hashed by `cls_flow` into `traffic_shaping_buckets` fixed classes (default `1024`). Bucket class and TBF handles use explicit contiguous hexadecimal IDs (`2:100..2:4ff` for 1024 buckets) so every `cls_flow` target exists; an HTB class lookup failure would otherwise fall back to the inner default class and bypass the per-bucket TBF leaves. Different peers hashing to the same bucket share one token-bucket state; collisions are accepted and there is no per-IP table or exact per-peer accounting.
- **Token-bucket behavior:** Each bucket leaf is a TBF queue with burst `traffic_shaping_burst_mb` (default `8` MB, validated integer `1..8`) and sustained rate `traffic_shaping_rate_kbit` (default `256` kbit/s). Up to the burst allowance passes initially, after which traffic is paced at the sustained rate; idle time refills tokens continuously at the sustained rate. There is no 24-hour idle reset, lifetime quota, or persistent per-IP state; burst/token state resets on reboot or service restart. Peers remain functional and throttled rather than blocked.
- **Kernel burst ceiling:** Current Linux/iproute2 TBF accepts effective bursts up to `8 MiB` (`8,388,608` bytes) cleanly, while larger values wrap/clamp to unintended effective values. The input is therefore constrained to `1..8` MB, and apply verifies the effective tc burst bytes equal `traffic_shaping_burst_mb * 1048576`.
- **Aggregate ceiling:** `traffic_shaping_aggregate_rate_mbit` (default `300`, positive integer) caps all shaped traffic in the HTB class above the buckets. Unshaped traffic is outside that cap.
- **Bounded state:** Each bucket TBF uses a bounded `64kb` queue limit (and classes share the aggregate HTB ceiling), avoiding unbounded backlog across buckets. The hierarchy itself creates one HTB class and one TBF qdisc per bucket (1024 of each by default), which is a static kernel object cost visible in `tc`. No helper daemon, eBPF program, custom kernel module, or new service is used.
- **Disable/destroy lifecycle:** With `manage_traffic_shaping = false`, apply removes the guard marker and hierarchy; if `manage_tc = true` it applies `tc_qdisc`, otherwise it restores the pre-shaper root qdisc recorded in the marker/state (or kernel default when the current root is the module shaper and no record exists). `terraform destroy` runs the same cleanup by invoking `torrent-host-apply.sh destroy`. Re-enabling shaping records the current root as the new pre-shaper origin if none is recorded.
- **Operator monitoring:** See [`MONITORING.md`](MONITORING.md) for read-only `tc`/`ss` commands to inspect bucket handle coverage, HTB direct-queue bypass, per-bucket rates/deltas, burst versus sustained behavior, and shaped versus ephemeral peer connections.

### Advisory Compose resource suggestion

`render_compose_suggestion = true` (the default) stages and installs `compose_suggestion_path` (default `./rendered/transmission-compose.suggested.yml`). The suggestion includes resource and priority guidance sized for a 16 GB host where Transmission is the primary service:

```yaml
services:
  transmission:
    network_mode: host
    mem_limit: 8192m
    mem_reservation: 4096m
    cpu_shares: 2048
    blkio_config:
      weight: 1000
    oom_score_adj: -500
```

- `mem_limit` (`suggested_mem_limit_mb`, default `8192`) caps container memory at 8 GiB, leaving half of a 16 GB host for the OS and other containers.
- `mem_reservation` (`suggested_mem_reservation_mb`, default `4096`) is a soft 4 GiB guarantee under host memory pressure; keep it less than or equal to `mem_limit`.
- `cpu_shares` (`suggested_cpu_shares`, default `2048`) is a relative CPU weight against Docker's default `1024`; it gives Transmission priority without a hard CPU cap.
- `blkio_config.weight` (`suggested_blkio_weight`, default `1000`, valid range `10–1000`) raises relative block-I/O priority; actual scheduling depends on the host block device and I/O scheduler.
- `oom_score_adj` (`suggested_oom_score_adj`, default `-500`, valid range `-1000–1000`) makes Transmission less likely to be OOM-killed under memory pressure.

Review the values, merge the applicable keys into the existing stack in Portainer, and recreate the container for them to take effect. Terraform never creates, updates, or restarts the Transmission container.

### Advisory daemon settings suggestion

`render_settings_suggestion = true` (the default) stages and installs `settings_suggestion_path` (default `./rendered/transmission-settings.suggested.json`). It is a wrapper, not a drop-in `settings.json`; `target_file` records `daemon_settings_file` for reference only. Example:

```json
{
  "metadata": {
    "managed-by": "terraform",
    "environment": "prod",
    "project": "torrent-performance-optimization"
  },
  "advisory_only": true,
  "target_file": "/opt/containers/transmission/data/settings.json",
  "instructions": "ADVISORY ONLY: Review these suggested Transmission daemon settings and apply them manually in Portainer. Merge only the suggested_settings keys; keep RPC authentication, credentials, paths, PUID/PGID, encryption, speed limits, and all unrelated settings unchanged. Terraform never reads or modifies target_file.",
  "suggested_settings": {
    "cache-size-mb": 4096,
    "download-queue-size": 10,
    "peer-limit-global": 500,
    "peer-limit-per-torrent": 100,
    "peer-port": 51414,
    "rpc-port": 9091
  }
}
```

Review `suggested_settings` and merge only those keys into the Portainer-managed daemon configuration (ideally with Transmission stopped or using its config reload). The module validates the rendered JSON in preflight with `jq -e` and refuses to install it if `settings_suggestion_path` resolves to the same path as `daemon_settings_file`. `peer-port` and `rpc-port` reuse the existing module variables so the suggestion stays aligned with the nftables rules. The default `cache-size-mb` of `4096` uses roughly 25% of a 16 GB host for Transmission's disk-I/O cache and helps reduce disk seeks and improve responsiveness on active torrents; a larger cache can hold more unwritten data if the daemon crashes, so tune it based on available RAM, storage, and other workloads. Queue and peer limits remain configurable (`download-queue-size` 10, `peer-limit-global` 500, `peer-limit-per-torrent` 100); no automatic merge or daemon restart occurs.

## Inputs

| Name | Type | Required | Default | Description |
|------|------|----------|---------|-------------|
| `interface` | `string` | no | `enp4s0` | Host network interface to tune with ethtool and tc (1–15 safe characters). |
| `peer_port` | `number` | no | `51414` | BitTorrent peer port allowed inbound (TCP and UDP). |
| `rpc_port` | `number` | no | `9091` | Transmission RPC port restricted to allowed source CIDRs. |
| `manage_sysctl` | `bool` | no | `true` | Render and apply host sysctl tuning. |
| `manage_nftables` | `bool` | no | `true` | Render and apply the module-owned nftables table and boot persistence. |
| `manage_ethtool` | `bool` | no | `true` | Apply ethtool ring size, offload, and coalescing settings. |
| `manage_tc` | `bool` | no | `true` | Set the plain root tc queueing discipline when traffic shaping is disabled. |
| `manage_traffic_shaping` | `bool` | no | `true` | Enable static tc egress shaping for matching IPv4 Transmission peer traffic; when enabled it owns the root qdisc independently of `manage_tc`. |
| `render_compose_suggestion` | `bool` | no | `true` | Render and install the advisory Compose file for Portainer. |
| `backup_existing` | `bool` | no | `true` | Back up existing managed files before changing them. |
| `sysctl_file` | `string` | no | `/etc/sysctl.d/99-torrent.conf` | Absolute path of the managed sysctl drop-in file. |
| `sysctl_settings` | `map(string)` | no | 16 tuned keys (see below) | Kernel parameters to write and apply. |
| `nftables_file` | `string` | no | `/etc/nftables.d/torrent-opt.nft` | Absolute path of the managed nftables rules file. |
| `nftables_table` | `string` | no | `inet torrent_opt` | Family and name of the module-owned nftables table. |
| `rpc_allowed_cidrs` | `list(string)` | no | `["127.0.0.1/8", "192.168.0.0/24"]` | Source CIDRs permitted to reach the Transmission RPC port. |
| `enable_syn_rate_limit` | `bool` | no | `false` | Enable optional per-source SYN rate limiting for the peer port. |
| `ethtool_ring_rx` | `string` | no | `"max"` | Requested RX ring size, or `"max"` to use the adapter pre-set maximum. |
| `ethtool_ring_tx` | `string` | no | `"max"` | Requested TX ring size, or `"max"` to use the adapter pre-set maximum. |
| `ethtool_features` | `map(bool)` | no | `{ gro = true, gso = true, tso = true, rx = true, tx = true, sg = true }` | NIC offload features to enable or disable. |
| `ethtool_adaptive_coalescing` | `bool` | no | `true` | Enable adapter adaptive RX/TX interrupt coalescing. |
| `tc_qdisc` | `string` | no | `fq_codel` | Root queueing discipline to apply when traffic shaping is disabled (`fq_codel` or `fq`). |
| `traffic_shaping_burst_mb` | `number` | no | `8` | Per-bucket TBF burst allowance in MB (integer 1–8, aligned to the current kernel TBF burst ceiling). |
| `traffic_shaping_rate_kbit` | `number` | no | `256` | Per-bucket sustained egress rate in kbit/s after burst (positive integer 1–10000000). |
| `traffic_shaping_aggregate_rate_mbit` | `number` | no | `300` | Aggregate egress ceiling in Mbit/s across all shaped Transmission traffic (positive integer 1–100000). |
| `traffic_shaping_buckets` | `number` | no | `1024` | Number of fixed destination-IPv4 hash buckets for per-bucket token buckets (positive integer 1–8192). |
| `compose_suggestion_path` | `string` | no | `./rendered/transmission-compose.suggested.yml` | Path of the advisory Portainer Compose suggestion file. Relative paths resolve from the Terraform working directory. |
| `suggested_network_mode` | `string` | no | `host` | Recommended container network mode in the suggestion (`host` or `bridge`). |
| `suggested_nofile_soft` | `number` | no | `131072` | Recommended soft `nofile` ulimit in the suggestion. |
| `suggested_nofile_hard` | `number` | no | `131072` | Recommended hard `nofile` ulimit in the suggestion. |
| `suggested_log_max_size` | `string` | no | `10m` | Recommended Docker log rotation size in the suggestion. |
| `suggested_log_max_file` | `number` | no | `3` | Recommended Docker log rotation file count in the suggestion. |
| `suggested_mem_limit_mb` | `number` | no | `8192` | Recommended Compose `mem_limit` for Transmission in MB (integer 512–65536); caps container memory at half of a 16 GB host. |
| `suggested_mem_reservation_mb` | `number` | no | `4096` | Recommended Compose `mem_reservation` soft memory guarantee in MB (integer 256–65536); keep less than or equal to `suggested_mem_limit_mb`. |
| `suggested_cpu_shares` | `number` | no | `2048` | Recommended Compose `cpu_shares` relative CPU weight (integer 2–262144); Docker default is `1024`, so `2048` gives roughly twice the relative share without a hard cap. |
| `suggested_blkio_weight` | `number` | no | `1000` | Recommended Compose `blkio_config.weight` relative block-I/O weight (integer 10–1000; default `500`). |
| `suggested_oom_score_adj` | `number` | no | `-500` | Recommended Compose `oom_score_adj` OOM-killer adjustment (integer `-1000` to `1000`; lower makes Transmission less likely to be killed). |
| `render_settings_suggestion` | `bool` | no | `true` | Render and install the advisory Transmission daemon settings suggestion JSON. |
| `settings_suggestion_path` | `string` | no | `./rendered/transmission-settings.suggested.json` | Path of the advisory daemon settings suggestion JSON file. Relative paths resolve from the Terraform working directory. |
| `daemon_settings_file` | `string` | no | `/opt/containers/transmission/data/settings.json` | Portainer-managed settings.json referenced in the suggestion; never read, modified, or output by Terraform. |
| `suggested_cache_size_mb` | `number` | no | `4096` | Suggested Transmission `cache-size-mb` value (integer 64–65536); `4096` uses ~25% of a 16 GB host for disk-I/O batching. |
| `suggested_peer_limit_global` | `number` | no | `500` | Suggested Transmission `peer-limit-global` value (integer 10–100000). |
| `suggested_peer_limit_per_torrent` | `number` | no | `100` | Suggested Transmission `peer-limit-per-torrent` value (integer 5–5000). |
| `suggested_download_queue_size` | `number` | no | `10` | Suggested Transmission `download-queue-size` value (integer 1–100). |

### Default `sysctl_settings`

| Key | Default Value |
|-----|---------------|
| `net.core.somaxconn` | `16384` |
| `net.ipv4.tcp_max_syn_backlog` | `8192` |
| `net.core.netdev_max_backlog` | `8192` |
| `net.core.rmem_max` | `16777216` |
| `net.core.wmem_max` | `16777216` |
| `net.ipv4.tcp_rmem` | `4096 131072 16777216` |
| `net.ipv4.tcp_wmem` | `4096 65536 16777216` |
| `net.ipv4.tcp_slow_start_after_idle` | `0` |
| `net.ipv4.tcp_mtu_probing` | `1` |
| `net.ipv4.tcp_fin_timeout` | `15` |
| `net.ipv4.tcp_tw_reuse` | `1` |
| `net.ipv4.ip_local_port_range` | `10240 65535` |
| `net.ipv4.tcp_max_tw_buckets` | `262144` |
| `vm.swappiness` | `10` |
| `vm.dirty_background_ratio` | `5` |
| `vm.dirty_ratio` | `10` |

## Outputs

| Name | Description |
|------|-------------|
| `sysctl_file_path` | Path to the managed sysctl drop-in file, or empty when sysctl management is disabled. |
| `sysctl_checksum` | SHA-256 checksum of the rendered sysctl drop-in file, or empty when disabled. |
| `nftables_file_path` | Path to the managed nftables rules file, or empty when nftables management is disabled. |
| `nftables_checksum` | SHA-256 checksum of the rendered nftables rules file, or empty when disabled. |
| `nftables_service_enabled` | `true` when `nftables.service` is enabled and configured to load the module table at boot. |
| `net_tune_script_path` | Path to the managed ethtool/tc/traffic-shaping apply script, or empty when ethtool, tc, and traffic shaping management are all disabled. |
| `net_tune_service_enabled` | `true` when `torrent-net-apply.service` is installed and enabled for boot-time persistence. |
| `compose_suggestion_path` | Path to the advisory Compose file for Portainer, or empty when rendering is disabled. |
| `compose_suggestion_checksum` | SHA-256 checksum of the advisory Compose file, or empty when rendering is disabled. |
| `settings_suggestion_path` | Path to the advisory Transmission daemon settings suggestion JSON, or empty when rendering is disabled. |
| `settings_suggestion_checksum` | SHA-256 checksum of the advisory daemon settings suggestion JSON, or empty when rendering is disabled. |
| `ethtool_ring_rx` | Effective configured RX ring size on the interface, or `0` when ethtool management is disabled. |
| `ethtool_ring_tx` | Effective configured TX ring size on the interface, or `0` when ethtool management is disabled. |
| `ethtool_applied` | Whether ethtool ring, offload, and coalescing settings were successfully applied. |
| `tc_qdisc_applied` | Effective root queueing discipline applied to the interface (`prio` while traffic shaping is active), or empty when both tc management and traffic shaping are disabled. |
| `traffic_shaping_applied` | `true` when the static tc shaping hierarchy for matching IPv4 Transmission egress is installed and verified. |
| `host_changes_applied` | `true` when all enabled host changes were applied and verified successfully. |
| `managed_files` | All persistent files managed by the module for enabled subsystems, including advisory suggestions when enabled; never includes the Portainer-managed `settings.json`. |

Persisted/checksummed artifacts are staged under `/var/lib/torrent-opt/rendered/`. Runtime output values are read from `/var/lib/torrent-opt/state.json` after apply.

## Security Notes

- The module contains no hardcoded secrets or credentials and never reads, writes, logs, or outputs Transmission RPC credentials. The daemon settings suggestion path (`/opt/containers/transmission/data/settings.json`) is rendered only as a target path string; the live file is never opened by Terraform, so password hashes and RPC credentials cannot enter state.
- The daemon settings suggestion is advisory only and contains no authentication, RPC credential, encryption, path, or speed-limit keys; the operator must preserve RPC authentication and apply suggested values manually in Portainer. Preflight refuses to write if `settings_suggestion_path` resolves to `daemon_settings_file`.
- RPC authentication is never disabled or altered; the nftables rules limit RPC access to `rpc_allowed_cidrs` (include the monitoring exporter/admin source address) and drop other RPC traffic.
- Input variables use allow-list validation to prevent injection into generated files and host commands.
- The advisory Compose suggestion does not enable `privileged` mode or host PID and changes only performance-relevant settings (network mode, memory ceiling/reservation, relative CPU and block-I/O weights, OOM-killer preference, ulimits, and log rotation). Relative weights are per-container defaults and do not reserve dedicated CPU or I/O bandwidth.
- `vm.swappiness` and dirty-ratio values are global host settings and affect all workloads; review them if other services have strict latency or memory requirements.
- On rollback the module never starts or stops `nftables.service`; it restores only the module-owned table and the unit enable state so a full `nft -f /etc/nftables.conf` cannot flush Docker rules while Docker runs.
- Traffic shaping uses only standard in-tree tc qdiscs/classifiers (`prio`, `htb`, `tbf`, `u32`, `cls_flow`); there is no helper daemon, eBPF, or custom kernel module. New numeric inputs are validated as integers/ranges in Terraform and revalidated in shell preflight to prevent tc command injection. An existing shaping guard marker without module ownership metadata causes preflight to fail rather than overwrite it.

## Validation

Run these commands in `modules/transmission/` (or with `-chdir=modules/transmission`):

```bash
terraform fmt -check -recursive
terraform init -backend=false
terraform validate
terraform plan -input=false -out=/tmp/opencode/transmission.tfplan
```

Use a non-`.tf` path such as `/tmp/opencode/transmission.tfplan` for binary plans so they are not loaded as configuration. `terraform validate` checks HCL and provider schema only. Host capabilities (nftables syntax, interface state, ethtool/tc support, required shaping kernel modules, fixed offload features, unsupported adaptive coalescing, scalar ranges, and settings suggestion JSON validity via `jq -e`) are validated at runtime by the preflight phase with no host changes; unsupported adaptive coalescing is reported as a warning and skipped, while unsupported ring/fixed-feature requests, missing tc modules, or out-of-range shaping values fail with an actionable error. Local static checks can also exercise the rendered `torrent-net-apply` and `torrent-host-apply.sh` with `bash -n`, the rendered nftables file with `nft -c -f`, and the rendered settings suggestion JSON with `jq -e`. The shaping tc hierarchy and verification can be exercised in an isolated network namespace (`unshare -n`) without mutating the live interface. Traffic-path validation should also send matched IPv4/TCP packets through a veth egress interface and confirm they reach the per-bucket TBF leaves, increment the HTB `direct_packets_stat` by zero (no fallback direct-queue bypass), enforce the configured burst/queue bounds, and leave non-peer-port traffic outside the shaped path; live validation can use `torrent-host-apply.sh preflight|apply|destroy` as root.
