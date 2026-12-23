# Specification: transmission

## Description

This module tunes the host operating system and network stack of the on-premises Docker host so the existing Transmission BitTorrent daemon can make the most of the available hardware and gigabit network. It manages host kernel parameters (sysctl) and network-stack configuration (nftables, ethtool, tc), and renders an advisory Docker Compose configuration that the operator can apply through Portainer. Transmission's container and its `settings.json` remain owned by Portainer and are not modified by this module.

## Cloud Provider

**Provider**: On-prem / bare metal (single Docker host; Terraform `hashicorp/local` and `hashicorp/null` providers)
**Service**: Host kernel and network-stack tuning for a Docker host running Transmission

## Project Type

Greenfield (Create new)

## How It Should Work

When the operator runs the module, Terraform renders the requested host configuration files (sysctl drop-in, nftables table, advisory Compose file, network tuning script and systemd unit) and applies the enabled host changes on the target machine:

- **sysctl**: Writes a drop-in file containing the tuned kernel parameters and applies it to the running host. The values cover connection backlogs, socket buffer maximums, TCP behavior for long-lived peer connections, ephemeral port range, TIME_WAIT handling, and conservative memory/writeback defaults. Persistence across reboots is provided by the existing `systemd-sysctl.service` loading `/etc/sysctl.d/*.conf`; no extra service is needed.
- **nftables**: Writes an owned table (default `inet torrent_opt`) that permits the BitTorrent peer port, restricts the Transmission RPC port to trusted source networks, and does not flush or alter Docker-managed or unrelated rules. The module enables the Debian `nftables.service` for boot-time persistence and ensures its boot configuration loads the module's drop-in alongside the existing base rules (via an `include` of `/etc/nftables.d/*.nft` or a `nftables.service` drop-in). Because the host's existing `/etc/nftables.conf` starts with `flush ruleset` and Docker installs its rules dynamically, the module never runs a full `nft -f /etc/nftables.conf` on the live host while Docker is running; runtime updates replace only the module-owned table. Docker-owned tables/chains must be intact before and after apply.
- **ethtool**: Applies supported NIC ring sizes, hardware offloads, and adaptive coalescing on the configured interface after checking that the adapter supports the requested settings.
- **tc**: Sets the root queueing discipline on the configured interface (default `fq_codel`) for fair queueing and bufferbloat control.
- **Persistence for ethtool/tc**: Because these settings are runtime-only in Linux, the module installs a root-owned script (default `/usr/local/sbin/torrent-net-apply`) and an enabled systemd oneshot unit (default `torrent-net-apply.service`) that reapplies the enabled ethtool and tc settings after the interface is available at every boot/device reappearance. The service is bound to the configured interface device (`sys-subsystem-net-devices-<interface>.device`) and ordered after it.
- **Compose suggestion**: Renders an advisory Compose file for Portainer that recommends host networking (so the host network sysctls apply to Transmission), a raised `nofile` ulimit, and bounded Docker log rotation. Terraform never creates, updates, or restarts the Transmission container; the operator reviews and applies the suggestion in Portainer.
- **Preflight, rollback & idempotency**: Before changing anything, all enabled subsystems are validated (privileges, interface presence, sysctl keys/values, nftables syntax and table ownership, ethtool capabilities, tc qdisc availability). Existing files are backed up before first change when `backup_existing` is enabled, and current runtime network settings are snapshotted. If any apply step fails, previous files and runtime settings are restored and the failure is reported. Re-applying with no changes performs no destructive actions and reports stable checksums/applied state.

The module targets a single `prod` host in a single run. It requires privilege to apply host-level settings and must surface actionable errors when permissions, interface availability, or driver support are insufficient.

## User Inputs (Parameters)

| Parameter | Type | Required | Default | Description |
|-----------|------|----------|---------|-------------|
| `interface` | string | no | `enp3s0` | Host network interface to tune with ethtool and tc |
| `peer_port` | number | no | `51414` | BitTorrent peer port allowed inbound (TCP/UDP) |
| `rpc_port` | number | no | `9091` | Transmission RPC port restricted to allowed source CIDRs |
| `manage_sysctl` | bool | no | `true` | Render and apply sysctl tuning |
| `manage_nftables` | bool | no | `true` | Render and apply the nftables table |
| `manage_ethtool` | bool | no | `true` | Apply ethtool ring/offload/coalescing settings |
| `manage_tc` | bool | no | `true` | Set the root tc qdisc on the interface |
| `render_compose_suggestion` | bool | no | `true` | Render the advisory Compose file for Portainer |
| `backup_existing` | bool | no | `true` | Back up existing managed files before changing them |
| `sysctl_file` | string | no | `/etc/sysctl.d/99-torrent.conf` | Path of the managed sysctl drop-in |
| `sysctl_settings` | map(string) | no | See defaults below | Kernel parameters to write and apply |
| `nftables_file` | string | no | `/etc/nftables.d/torrent-opt.nft` | Path of the managed nftables rules file |
| `nftables_table` | string | no | `inet torrent_opt` | Name/family of the module-owned nftables table |
| `rpc_allowed_cidrs` | list(string) | no | `["127.0.0.1/8", "192.168.0.0/24"]` | Source CIDRs permitted to reach the RPC port |
| `enable_syn_rate_limit` | bool | no | `false` | Enable optional SYN rate limiting for the peer port |
| `ethtool_ring_rx` | string | no | `"max"` | Requested RX ring size (or `"max"`; preflight-checked) |
| `ethtool_ring_tx` | string | no | `"max"` | Requested TX ring size (or `"max"`; preflight-checked) |
| `ethtool_features` | map(bool) | no | `gro=true, gso=true, tso=true, rx=true, tx=true, sg=true` | NIC offload features to enable |
| `ethtool_adaptive_coalescing` | bool | no | `true` | Enable adaptive RX/TX interrupt coalescing |
| `tc_qdisc` | string | no | `fq_codel` | Root qdisc to apply (`fq_codel` default; `fq` optional) |
| `compose_suggestion_path` | string | no | `./rendered/transmission-compose.suggested.yml` | Path of the advisory Compose file |
| `suggested_network_mode` | string | no | `host` | Recommended container network mode in the suggestion |
| `suggested_nofile_soft` | number | no | `131072` | Recommended soft `nofile` ulimit |
| `suggested_nofile_hard` | number | no | `131072` | Recommended hard `nofile` ulimit |
| `suggested_log_max_size` | string | no | `10m` | Recommended Docker log rotation size |
| `suggested_log_max_file` | number | no | `3` | Recommended Docker log rotation file count |

**Default `sysctl_settings`:**

| Key | Default Value | Purpose |
|-----|---------------|---------|
| `net.core.somaxconn` | `16384` | Accept bursts of inbound peer connections |
| `net.ipv4.tcp_max_syn_backlog` | `8192` | Half-open connection backlog |
| `net.core.netdev_max_backlog` | `8192` | Absorb RX bursts without drops |
| `net.core.rmem_max` | `16777216` | Maximum socket receive buffer |
| `net.core.wmem_max` | `16777216` | Maximum socket send buffer |
| `net.ipv4.tcp_rmem` | `4096 131072 16777216` | TCP receive buffer autotuning range |
| `net.ipv4.tcp_wmem` | `4096 65536 16777216` | TCP send buffer autotuning range |
| `net.ipv4.tcp_slow_start_after_idle` | `0` | Keep congestion window on long-lived seeds after idle |
| `net.ipv4.tcp_mtu_probing` | `1` | Recover from PMTU black holes |
| `net.ipv4.tcp_fin_timeout` | `15` | Release closed sockets faster under churn |
| `net.ipv4.tcp_tw_reuse` | `1` | Reuse TIME_WAIT sockets for outbound peer connections |
| `net.ipv4.ip_local_port_range` | `10240 65535` | Wider ephemeral port range for many outbound sockets |
| `net.ipv4.tcp_max_tw_buckets` | `262144` | Headroom for TIME_WAIT buckets under churn |
| `vm.swappiness` | `10` | Keep Transmission memory out of swap |
| `vm.dirty_background_ratio` | `5` | Smaller writeback bursts reduce HDD read stalls |
| `vm.dirty_ratio` | `10` | Bound dirty-page accumulation |

## Expected Outputs (Status)

| Field | Type | Description |
|-------|------|-------------|
| `sysctl_file_path` | string | Path to the managed sysctl drop-in file |
| `sysctl_checksum` | string | SHA-256 checksum of the rendered sysctl file (drift detection) |
| `nftables_file_path` | string | Path to the managed nftables rules file |
| `nftables_checksum` | string | SHA-256 checksum of the rendered nftables file |
| `nftables_service_enabled` | bool | True when `nftables.service` is enabled and configured to load the module table at boot |
| `net_tune_script_path` | string | Path to the managed ethtool/tc apply script |
| `net_tune_service_enabled` | bool | True when `torrent-net-apply.service` is installed and enabled for boot-time persistence |
| `compose_suggestion_path` | string | Path to the advisory Compose file for Portainer |
| `compose_suggestion_checksum` | string | SHA-256 checksum of the suggested Compose file |
| `ethtool_ring_rx` | number | Effective configured RX ring size |
| `ethtool_ring_tx` | number | Effective configured TX ring size |
| `ethtool_applied` | bool | Whether ethtool settings were successfully applied |
| `tc_qdisc_applied` | string | Effective root qdisc on the interface (e.g. `fq_codel`) |
| `host_changes_applied` | bool | True when all enabled host changes applied successfully |
| `managed_files` | list(string) | All files written by the module |

## Security Requirements

- **RPC authentication remains enabled**: The module never disables or alters Transmission RPC authentication and never reads, writes, logs, or outputs RPC credentials. Credentials stay owned by Portainer/Transmission configuration.
- **RPC exposure restricted**: nftables permits the RPC port only from `rpc_allowed_cidrs` (defaults: loopback and LAN). The ruleset must preserve access for the monitoring exporter/admin sources; a preflight/validation check warns if the configured allow-list would block all configured trusted networks or the operator's LAN.
- **No weakening of peer security for performance**: The module does not advise disabling peer encryption or other transport protections in the Compose suggestion.
- **Least privilege in container suggestion**: The advisory Compose file does not enable `privileged` or host PID, preserves `PUID`/`PGID` operation, and changes only performance-relevant container settings (network mode, ulimits, log rotation).
- **No hardcoded secrets** in any module file, template, default, or output.
- **Input validation**: `sysctl_settings` keys/values, CIDRs, interface name, paths, and qdisc names are validated against safe allow-lists to prevent injection into generated files and host commands.
- **Host apply runs only targeted operations**: Host changes are applied only for enabled subsystems, after preflight validation and backups of existing files when `backup_existing` is true. The module never flushes Docker-owned or unrelated nftables tables/chains, and generated scripts/systemd units are root-owned and not world-writable.

## Configuration Constraints

- Single host, single `prod` environment; no multi-host or remote-execution backend.
- Applying host changes requires running Terraform with sufficient privilege (root or pre-configured sudo) directly on the host.
- The configured `interface` must exist and be administratively up; otherwise preflight fails clearly before any host change is made.
- `ethtool` ring sizes and offload features must be supported by the NIC driver; requested values are preflighted against device capabilities and unsupported requests must fail with an actionable error rather than silently degrade.
- `tc_qdisc` must be available in the running kernel; unsupported qdiscs fail clearly. Applying tc replaces the existing root qdisc on the interface, so any pre-existing qdisc configuration on that interface is superseded. tc is applied with `replace` for idempotency.
- **nftables persistence and Docker coexistence**: The module enables Debian's `nftables.service` and ensures its boot configuration loads the module-owned drop-in alongside the existing `/etc/nftables.conf` base rules (via an `include "/etc/nftables.d/*.nft"` directive or a `nftables.service` drop-in). Because `/etc/nftables.conf` contains `flush ruleset` and Docker adds its rules dynamically after boot, the module must never run a full `nft -f /etc/nftables.conf` on a live host where Docker is running; runtime updates replace only the module-owned table (`inet torrent_opt`) atomically. Preflight and post-apply checks verify Docker-owned tables/chains remain present and unchanged; a mismatch fails the apply and triggers rollback.
- **ethtool/tc persistence**: The module installs a root-owned `/usr/local/sbin/torrent-net-apply` script and an enabled `torrent-net-apply.service` systemd oneshot unit bound/ordered to `sys-subsystem-net-devices-<interface>.device`, so ring sizes, offloads, coalescing, and the root qdisc are reapplied at every boot and device reappearance. The service is idempotent and respects the `manage_ethtool` / `manage_tc` toggles.
- **Transactional apply**: Preflight validates all enabled subsystems before any change. If a step fails partway through apply, previous files and snapshotted runtime network settings are restored, any newly enabled unit is disabled/removed as appropriate, and the partial failure is reported clearly.
- sysctl settings are host/network-namespace scoped: for Transmission to benefit from the `net.*` values it must run in the host network namespace. The module only advises this in the Compose suggestion; the operator applies it in Portainer. sysctl persistence is already provided by `systemd-sysctl.service` at boot.
- `vm.swappiness` and dirty-ratio values are global host settings and affect all workloads on the machine; the defaults are conservative but should be reviewed if other services have strict latency/memory needs.
- `sysctl_settings` supports kernel sysctl keys with safe characters; invalid keys or values fail validation before any file is written or command runs.
- Applying nftables must not lock out the operator or the monitoring exporter scraping RPC; `rpc_allowed_cidrs` is the single control point and must include the exporter's source address.
- The module is idempotent: repeated applies with unchanged inputs and no drift make no content changes and report stable checksums/applied status.

## Acceptance Criteria

- [ ] Operator can run the module with minimal required configuration (all inputs have defaults; `interface` can be overridden)
- [ ] Host files carry metadata header comments (`managed-by=terraform`, `environment=prod`, `project=torrent-performance-optimization`) where file syntax permits; cloud-resource tag labels are not applicable because no Docker/cloud resources are managed
- [ ] No hardcoded secrets or credentials anywhere in the module
- [ ] Required security measures enforced by default: RPC authentication untouched, RPC exposure restricted to allowed CIDRs, no privileged container suggestion, input validation prevents injection
- [ ] Disabled subsystems (`manage_* = false`, `render_compose_suggestion = false`) are neither rendered nor applied
- [ ] Rendered checksums and applied flags reflect the actual final state on the host, including `nftables_service_enabled` and `net_tune_service_enabled`
- [ ] `nftables.service` is enabled and its boot configuration loads the module-owned table alongside the base rules; Docker-owned tables/chains are unchanged before and after apply, and Docker networking still functions
- [ ] `/usr/local/sbin/torrent-net-apply` and `torrent-net-apply.service` are installed root-owned, enabled, bound/ordered to the interface device, and restoring ethtool/tc settings works after a reboot or device reappearance
- [ ] sysctl drop-in persists across reboot via `systemd-sysctl.service` without an extra unit
- [ ] Preflight failure makes no host changes; a failure partway through apply restores backups and snapshotted runtime settings
- [ ] ethtool unsupported settings, missing interface, unsupported tc qdisc, missing privilege, conflicting nftables table, and nftables validation failures are surfaced clearly with actionable error messages
- [ ] Re-running with no changes is idempotent; backups are created before the first modification when enabled
- [ ] Existing Compose-managed Transmission container and `settings.json` are not modified by the module
- [ ] Advisory Compose suggestion contains host network mode, raised nofile ulimits, bounded log rotation, and preserves PUID/PGID

## Out of Scope

- Managing, creating, updating, restarting, or removing the Transmission container or its `settings.json` (owned by Portainer)
- Applying the suggested Docker Compose changes
- Installing or upgrading Docker, Portainer, Transmission, nftables, iproute2/tc, or ethtool
- Modifying Transmission-specific tuning values via RPC or `settings.json` (e.g. peer limits, speed limits, cache size); the operator applies any such changes in Portainer, guided by the Compose suggestion/advice only
- Storage/disk tuning (I/O scheduler, read-ahead, SnapRAID, mergerfs, filesystem options)
- CPU tuning (governor, IRQ affinity, RPS/RFS), NIC driver/firmware updates, and link negotiation changes
- Enabling TCP congestion-control algorithms such as BBR (only the root qdisc setting is in scope)
- Bandwidth shaping, traffic policing, or per-peer QoS rules with tc/nftables
- Monitoring stack (InfluxDB/Grafana/exporter), alerting, and dashboards
- Multi-host, multi-region, or cloud-provider resources
