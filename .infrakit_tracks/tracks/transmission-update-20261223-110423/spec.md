# Update Specification: transmission

## Change Overview

| Property | Value |
|----------|-------|
| **Change Type** | Additive (new optional inputs enabled by default; default-on host behavior change after re-apply) |
| **Migration Required** | No (existing callers need no configuration changes; set `manage_traffic_shaping = false` to retain previous root-qdisc behavior) |
| **State Impact** | In-place |
| **Track** | `transmission-update-20261223-110423` |

## Existing Module (Current State)

**Provider**: `hashicorp/local ~> 2.5` and `hashicorp/null ~> 3.2` (no `provider` or `backend` blocks; Terraform `>= 1.6, < 2.0`)
**Module Directory**: `modules/transmission/`
**Resources**: `local_file` (sysctl, nftables, nftables_dropin, net_tune_script, net_tune_service, compose_suggestion, settings_suggestion, host_apply_script), `null_resource` (preflight, apply)

**Variables (Current, 33):**

| Variable | Type | Required | Default | Description |
|----------|------|----------|---------|-------------|
| `interface` | `string` | no | `enp3s0` | Host network interface tuned with ethtool and tc |
| `peer_port` | `number` | no | `51414` | BitTorrent peer port allowed inbound (TCP and UDP) |
| `rpc_port` | `number` | no | `9091` | Transmission RPC port restricted to allowed source CIDRs |
| `manage_sysctl` | `bool` | no | `true` | Render and apply host sysctl tuning |
| `manage_nftables` | `bool` | no | `true` | Render and apply module-owned nftables table and boot persistence |
| `manage_ethtool` | `bool` | no | `true` | Apply ethtool ring size, offload, and coalescing settings |
| `manage_tc` | `bool` | no | `true` | Set the root tc queueing discipline on the interface |
| `render_compose_suggestion` | `bool` | no | `true` | Render and install advisory Compose file for Portainer |
| `backup_existing` | `bool` | no | `true` | Back up existing managed files before changing them |
| `sysctl_file` | `string` | no | `/etc/sysctl.d/99-torrent.conf` | Managed sysctl drop-in path |
| `sysctl_settings` | `map(string)` | no | 16 tuned keys | Kernel parameters to write and apply |
| `nftables_file` | `string` | no | `/etc/nftables.d/torrent-opt.nft` | Managed nftables rules path |
| `nftables_table` | `string` | no | `inet torrent_opt` | Module-owned nftables table |
| `rpc_allowed_cidrs` | `list(string)` | no | `["127.0.0.1/8", "192.168.0.0/24"]` | Source CIDRs permitted to reach the RPC port |
| `enable_syn_rate_limit` | `bool` | no | `false` | Enable optional SYN rate limiting for the peer port |
| `ethtool_ring_rx` | `string` | no | `max` | Requested RX ring size or `max` |
| `ethtool_ring_tx` | `string` | no | `max` | Requested TX ring size or `max` |
| `ethtool_features` | `map(bool)` | no | `{gro,gso,tso,rx,tx,sg = true}` | NIC offload features |
| `ethtool_adaptive_coalescing` | `bool` | no | `true` | Enable adapter adaptive RX/TX coalescing |
| `tc_qdisc` | `string` | no | `fq_codel` | Root qdisc when tc management is enabled |
| `compose_suggestion_path` | `string` | no | `./rendered/transmission-compose.suggested.yml` | Advisory Compose suggestion path |
| `suggested_network_mode` | `string` | no | `host` | Recommended network mode in Compose suggestion |
| `suggested_nofile_soft` | `number` | no | `131072` | Recommended soft nofile ulimit |
| `suggested_nofile_hard` | `number` | no | `131072` | Recommended hard nofile ulimit |
| `suggested_log_max_size` | `string` | no | `10m` | Recommended Docker log rotation size |
| `suggested_log_max_file` | `number` | no | `3` | Recommended Docker log rotation file count |
| `render_settings_suggestion` | `bool` | no | `true` | Render and install advisory daemon settings suggestion JSON |
| `settings_suggestion_path` | `string` | no | `./rendered/transmission-settings.suggested.json` | Advisory daemon settings suggestion path |
| `daemon_settings_file` | `string` | no | `/opt/containers/transmission/data/settings.json` | Portainer-managed settings target; never read or modified |
| `suggested_cache_size_mb` | `number` | no | `1024` | Suggested `cache-size-mb` value |
| `suggested_peer_limit_global` | `number` | no | `500` | Suggested `peer-limit-global` value |
| `suggested_peer_limit_per_torrent` | `number` | no | `100` | Suggested `peer-limit-per-torrent` value |
| `suggested_download_queue_size` | `number` | no | `10` | Suggested `download-queue-size` value |

**Outputs (Current, 17):** `sysctl_file_path`, `sysctl_checksum`, `nftables_file_path`, `nftables_checksum`, `nftables_service_enabled`, `net_tune_script_path`, `net_tune_service_enabled`, `compose_suggestion_path`, `compose_suggestion_checksum`, `settings_suggestion_path`, `settings_suggestion_checksum`, `ethtool_ring_rx`, `ethtool_ring_tx`, `ethtool_applied`, `tc_qdisc_applied`, `host_changes_applied`, `managed_files`.

## Proposed Changes

### ADD: New Elements

| Element | Type | Required | Default | Description |
|---------|------|----------|---------|-------------|
| `manage_traffic_shaping` | `bool` | no | `true` | Enable static tc egress traffic shaping for Transmission peer traffic |
| `traffic_shaping_burst_mb` | `number` | no | `8` | Per-hash-bucket initial burst allowance in MB (token-bucket burst); range `1..8` aligned to current kernel TBF limit |
| `traffic_shaping_rate_kbit` | `number` | no | `256` | Per-hash-bucket sustained egress rate in kbit/s after burst, positive integer |
| `traffic_shaping_aggregate_rate_mbit` | `number` | no | `300` | Aggregate egress ceiling in Mbit/s across all shaped Transmission traffic, positive integer |
| `traffic_shaping_buckets` | `number` | no | `1024` | Fixed number of destination-IPv4 hash buckets for per-peer token buckets, positive integer |
| `traffic_shaping_applied` (output) | `bool` | n/a | n/a | `true` when the shaper hierarchy for matching Transmission egress is installed and verified |

### Behavior Specification

- **Traffic matched:** TCP, IPv4 only (host IPv6 is disabled), egress on `var.interface` (`enp3s0`), source TCP port `var.peer_port` (51414). Only matching Transmission peer traffic is shaped; non-Transmission traffic is left unshaped. Outbound-initiated Transmission connections using ephemeral source ports are explicitly out of scope.
- **Per-peer approximation:** Destination IPv4 is hashed into `traffic_shaping_buckets` fixed buckets. Peers hashing to the same bucket share its token-bucket state; collisions are accepted.
- **Per-bucket shaping:** Standard tc token-bucket behavior — up to `traffic_shaping_burst_mb` (default 8 MB) initial burst, then sustained `traffic_shaping_rate_kbit` (default 256 kbit/s). Token refill occurs continuously at the sustained rate when idle. No 24-hour idle reset or persistent state is implemented; burst state resets on reboot/service restart. Peers remain functional and connected at the reduced rate rather than being blocked.
- **Kernel burst limit:** The current kernel/iproute2 TBF implementation accepts burst values up to 8 MB (`8,388,608` bytes) exactly, while values above the kernel ceiling (~8.79 MB) wrap/clamp to unintended effective bursts. `traffic_shaping_burst_mb` is therefore constrained to `1..8` with default `8`; apply verifies the effective tc burst matches the requested value in bytes.
- **Aggregate cap:** `traffic_shaping_aggregate_rate_mbit` (default 300 Mbit/s) applies across all shaped Transmission traffic combined, not to unshaped traffic.
- **Implementation constraint:** Static tc/nftables only. No helper daemon, no eBPF, no custom kernel module. Use standard in-tree kernel tc qdiscs/classifiers/modules; nftables may be used only if needed. No persistent per-IP state file.
- **Persistence:** The existing `torrent-net-apply` script/unit must include shaping and reinstall it at boot and interface reappearance (along with ethtool/tc tuning). `net_tune_enabled` (script/unit existence) includes `manage_traffic_shaping` as well as `manage_ethtool` and `manage_tc`.
- **Interaction with tc:** `manage_traffic_shaping` is independent of `manage_tc`. When `manage_traffic_shaping = true`, shaping owns the root qdisc on `var.interface` and replaces the plain `tc_qdisc` root. `manage_tc`/`tc_qdisc` apply the root qdisc only when shaping is disabled. `manage_ethtool` behavior is unchanged.
- **Preflight:** Read-only preflight verifies the interface exists/is usable and required standard tc qdisc/classifier/action capabilities are available in the running kernel, failing with clear errors before any host change. Invalid/unsupported static tc requests fail clearly.
- **Transactional apply/rollback:** Shaping is installed atomically with the rest of host apply, verified at runtime, and recorded in `/var/lib/torrent-opt/state.json`. Any failure triggers rollback of files and runtime tc state, including restoring the previous root qdisc.
- **Cleanup / disable:** When `manage_traffic_shaping = false`, apply removes the module-owned shaper hierarchy. If `manage_tc` remains enabled, `tc_qdisc` is reapplied as root; otherwise the recorded pre-shaper root qdisc is restored.
- **Destroy:** A real `terraform destroy` actively removes the shaper hierarchy at runtime (via destroy-time host cleanup) and restores the root qdisc that existed before the shaper was applied. Disabling only shaping while `manage_tc` remains enabled reapplies `tc_qdisc`.
- **Unchanged artifacts:** Advisory Compose suggestion, advisory daemon settings suggestion JSON (no speed-limit keys added), nftables rules, sysctl tuning, ethtool settings, and existing outputs/checksums remain semantically unchanged except new output and state/script integration.

### MODIFY: Changed Elements

| Element | Current | New | Impact |
|---------|---------|-----|--------|
| `main.tf` | Stages render/apply artifacts and dependencies | Stage updated `torrent-net-apply` and `torrent-host-apply` content with shaper inputs; include `manage_traffic_shaping` in triggers, `managed_files`, runtime state, and cleanup/destroy wiring | Non-breaking |
| `templates/net-apply.sh.tftpl` | Applies ethtool and plain root `tc_qdisc` | Applies shaper hierarchy when enabled, plain `tc_qdisc` only when shaping disabled, while preserving boot/interface persistence | Non-breaking syntactically; default-on host behavior change |
| `templates/host-apply.sh.tftpl` | Preflight/apply/rollback/cleanup/verify for existing subsystems | Add shaper preflight, snapshot/apply/verify/rollback, disabled cleanup, root-qdisc restoration, and destroy cleanup | Non-breaking syntactically; host behavior change |
| `outputs.tf` | 17 outputs | Add `traffic_shaping_applied`; keep existing outputs and `managed_files` semantics | Additive |
| `variables.tf` | 33 variables | Add 5 validated inputs | Additive |
| `README.md` | Documents current module | Document shaping inputs, behavior, limitations (hash buckets, IPv4/source-port matching, no idle persistence), cleanup/destroy behavior, and validation checks | Documentation |
| `templates` / destroy wiring | No destroy-time host cleanup | Add runtime removal of shaper on `terraform destroy` and root-qdisc restore | Additive behavior required by user |

### REMOVE: Deprecated Elements

| Element | Reason | Migration Path |
|---------|--------|----------------|
| _(none)_ | — | — |

## Security Requirements

- No hardcoded secrets or credentials; continue never reading, writing, logging, or outputting `/opt/containers/transmission/data/settings.json` or RPC credentials/hashes.
- Validate all new numeric inputs with explicit types, descriptions, and safe ranges/allow-list conditions to prevent injection into rendered scripts/tc commands.
- Use only standard in-tree tc features available on the host; verify in read-only preflight before changes and fail safely without partial host modification.
- Preserve Docker coexistence and existing nftables/sysctl/ethtool behavior; never flush the ruleset or disrupt unrelated host services.
- Ensure rollback and cleanup restore the pre-shaper root qdisc and do not leave stale shaper rules/classes/filters or files after failure, disable, or destroy.
- Do not disable RPC authentication, do not alter Transmission daemon settings, and keep RPC restricted to `rpc_allowed_cidrs`.
- No helper daemon, eBPF, or custom kernel module; no new external dependencies beyond existing host tools (`tc`, `ip`, etc.).

## Out of Scope

- IPv6 traffic shaping (IPv6 is disabled on the host).
- Shaping inbound/download traffic or outbound-initiated Transmission connections using ephemeral source ports.
- Exact one-time 8 MB lifetime quota with 24-hour idle reset or persistent per-IP state across reboots.
- Modifying Transmission daemon settings or the advisory settings suggestion JSON to add Transmission-level speed limits; aggregate limit remains manually configured in Portainer.
- Changing the existing Compose suggestion, nftables behavior, sysctl keys, ethtool behavior, or provider/backend configuration.
- Helper daemons/services, eBPF programs, or custom kernel modules.

## Acceptance Criteria

- [ ] All ADD variables and the `traffic_shaping_applied` output implemented with types, descriptions, defaults, and validation.
- [ ] Egress TCP traffic on `interface` from source port `peer_port` (IPv4) is shaped with fixed destination-IP hash buckets; non-matching traffic is unshaped.
- [ ] Per-bucket burst defaults to 8 MB (validated range `1..8` within current kernel limits) and sustained rate to 256 kbit/s; aggregate cap defaults to 300 Mbit/s across shaped Transmission traffic only.
- [ ] Shaping is static tc/nftables only (no helper/eBPF/custom module), preflight checks required kernel capabilities read-only, and boot persistence reinstalls shaping.
- [ ] `manage_traffic_shaping` is independent of `manage_tc`; when enabled it owns the root qdisc, and disabling restores `tc_qdisc` if `manage_tc` is enabled otherwise the recorded pre-shaper root qdisc.
- [ ] `terraform destroy` actively removes the shaper hierarchy at runtime and restores the pre-shaper root qdisc.
- [ ] Failed apply rolls back shaper and root qdisc with clear errors; idempotent re-apply performs no destructive host changes.
- [ ] Existing advisory suggestions, settings.json isolation, nftables/sysctl/ethtool behavior, and outputs remain intact; no secrets enter state/output.
- [ ] Validation gate passes: `terraform fmt -check -recursive`, isolated `terraform init -backend=false` + `terraform validate`, rendered scripts `bash -n`, rendered nftables `nft -c -f`, advisory JSON `jq -e` as applicable.
- [ ] README and InfraKit artifacts updated; manual README acceptance completed.

## Architecture Decision

**Selected Option**: Option A — Isolated two-stage `prio` + HTB aggregate + per-bucket TBF leaves
**Rationale**: The existing host carries unrelated Docker/management traffic on `enp3s0`; keeping non-Transmission traffic out of the shaper via a `prio` default band avoids accidental throttling. An explicit HTB aggregate class enforces the 300 Mbit/s ceiling, and per-bucket TBF token buckets provide predictable 8 MB burst / 256 kbit/s sustained behavior with static tc only.

### Implementation Approach
- Integrate static tc shaping into the existing `torrent-net-apply` script and `torrent-net-apply.service` boot/interface persistence, not a new service or helper daemon.
- Build the qdisc hierarchy when `manage_traffic_shaping = true`:
  - Root `prio` qdisc separates the default unshaped band from the shaping band.
  - A protocol-ip filter matches TCP source port `peer_port` into the shaping band.
  - Inside the shaping band, an HTB aggregate parent caps combined shaped traffic at `traffic_shaping_aggregate_rate_mbit`.
  - A `cls_flow` hash over destination IPv4 (`traffic_shaping_buckets` fixed buckets) selects per-bucket classes; each bucket has a TBF qdisc with `burst` = `traffic_shaping_burst_mb` (validated `1..8` MB, default `8`) and `rate` = `traffic_shaping_rate_kbit`.
  - Per-bucket queue `limit` is bounded to avoid unbounded memory across buckets; hash collisions share bucket state as specified.
- When `manage_traffic_shaping = false`, apply current plain root `tc_qdisc` behavior if `manage_tc = true`; otherwise restore the recorded pre-shaper root qdisc.
- Extend `host-apply.sh` preflight (read-only capability checks for required tc qdiscs/classifiers), transactional apply/verify, snapshot/rollback, disabled-subsystem cleanup, and state output `traffic_shaping_applied`.
- Snapshot the root qdisc before first applying shaping and restore it on disable/destroy. Add a destroy-time `local-exec` cleanup path so `terraform destroy` removes the shaper hierarchy and restores the recorded pre-shaper root qdisc.
- Keep all existing artifacts, advisory suggestions, nftables/sysctl/ethtool behavior, and daemon settings isolation unchanged.

### State Impact Details
- State operation: in-place update of existing `local_file`/`null_resource` resources plus new runtime output/state fields; no resource renames.
- `moved` blocks required: No.
- Caller configuration changes: None required. Existing callers get shaping enabled by default on re-apply; set `manage_traffic_shaping = false` to preserve the previous root-qdisc behavior.

### Backward Compatibility Notes
Existing callers remain syntactically compatible. Because `manage_traffic_shaping` defaults to `true`, the next apply will replace the root qdisc with the shaping hierarchy, adding ~1024 bucket objects and altering egress behavior for matching Transmission peer traffic. Preflight failure leaves the host unchanged; rollback restores the pre-shaper root qdisc. The module remains static tc/nftables only with no new external dependencies beyond standard in-tree tc kernel modules and existing host tools.
