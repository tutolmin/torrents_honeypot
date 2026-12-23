# Implementation Plan: transmission

## Summary

Build a Terraform module that tunes the host OS and network stack for the Portainer-managed Transmission daemon: renders and applies host sysctl settings, manages an nftables table while preserving Docker rules and enabling boot persistence, applies ethtool/tc settings with a persistent systemd oneshot service, and renders advisory suggestions for Portainer (both the Compose configuration and the Transmission daemon `settings.json`). The module does not create, read, or modify the Transmission container or `/opt/containers/transmission/data/settings.json`; daemon settings are suggested only for operator review and manual application through Portainer.

## Infrastructure Context

| Property | Value |
|----------|-------|
| **Track** | `transmission-20261222-144513` |
| **Cloud Provider** | On-prem / bare metal (single Docker host) — from context.md |
| **Module Directory** | `./modules/transmission/` |

## Tech Stack

| Component | Version |
|-----------|---------|
| Terraform | `>= 1.6, < 2.0` (installed 1.17.3) |
| Provider: local | `hashicorp/local ~> 2.5` |
| Provider: null | `hashicorp/null ~> 3.2` |

## Provider Schema Verification

Terraform Registry pages were not directly reachable from this environment (web search returned HTTP 403; registry fetch failed), so schemas were verified from the canonical upstream provider documentation on GitHub:

- `https://raw.githubusercontent.com/hashicorp/terraform-provider-local/main/docs/resources/file.md`
- `https://raw.githubusercontent.com/hashicorp/terraform-provider-null/main/docs/resources/resource.md`

| Resource | Verified arguments | Verified attributes |
|----------|--------------------|---------------------|
| `local_file` | Required: `filename` (string). Optional: `content` (string), `file_permission` (string, default `"0777"`), `directory_permission` (string, default `"0777"`); exactly one of `content`, `content_base64`, `source`, deprecated `sensitive_content` | `content_sha256` (read-only string), `content_base64sha256`, `content_sha1`, `content_md5`, `id` |
| `null_resource` | Optional: `triggers` (map of string); supports Terraform `provisioner "local-exec"` | `id` (string, random at create) |

No provider or backend block is included in the module (`provider`, `backend`, and state configuration belong to the live root configuration). The daemon settings suggestion feature adds no new provider resource type: it reuses the verified `local_file` schema and is rendered/installed by the existing `null_resource` orchestrator.

## File Structure

```text
modules/transmission/
├── main.tf                       # locals, staged local_file renders, preflight/apply null_resources
├── variables.tf                  # 33 input variables with types/defaults/validations
├── outputs.tf                    # 17 outputs
├── versions.tf                   # required_version + local/null provider constraints
├── README.md                     # usage documentation
└── templates/
    ├── sysctl.tftpl              # sysctl drop-in with metadata header
    ├── nftables.tftpl            # module-owned nftables table with optional SYN rate limit
    ├── net-apply.sh.tftpl        # root-owned /usr/local/sbin/torrent-net-apply (ethtool + tc)
    ├── net-apply.service.tftpl   # systemd oneshot unit bound/ordered to the interface device
    ├── nftables-dropin.conf.tftpl # systemd drop-in for nftables.service (boot load + ordering)
    ├── compose-suggestion.yml.tftpl # advisory docker-compose override for Portainer
    ├── settings-suggestion.json.tftpl # advisory Transmission daemon settings suggestion JSON
    └── host-apply.sh.tftpl       # orchestrator: preflight / apply / rollback / state JSON
```

Internal staging directory (rendered by `local_file`, installed to final paths by the orchestrator script): `/var/lib/torrent-opt/rendered/`. The advisory daemon settings suggestion is staged as `/var/lib/torrent-opt/rendered/transmission-settings.suggested.json` and installed to `settings_suggestion_path` (default `./rendered/transmission-settings.suggested.json`); the live Portainer-managed `/opt/containers/transmission/data/settings.json` is referenced only as a string target path in the artifact and is never opened or altered by Terraform.

## Input Variables Design

| Variable | Type | Required | Default | Description | Validation |
|----------|------|----------|---------|-------------|------------|
| `interface` | `string` | no | `enp3s0` | Host network interface to tune with ethtool and tc | `^[A-Za-z0-9_.-]{1,15}$` (Linux IFNAMSIZ safe, prevents option injection) |
| `peer_port` | `number` | no | `51414` | BitTorrent peer port allowed inbound (TCP/UDP) | `1..65535` |
| `rpc_port` | `number` | no | `9091` | Transmission RPC port restricted to allowed source CIDRs | `1..65535` |
| `manage_sysctl` | `bool` | no | `true` | Render and apply sysctl tuning | — |
| `manage_nftables` | `bool` | no | `true` | Render and apply the nftables table | — |
| `manage_ethtool` | `bool` | no | `true` | Apply ethtool ring/offload/coalescing settings | — |
| `manage_tc` | `bool` | no | `true` | Set the root tc qdisc on the interface | — |
| `render_compose_suggestion` | `bool` | no | `true` | Render the advisory Compose file for Portainer | — |
| `backup_existing` | `bool` | no | `true` | Back up existing managed files before changing them | — |
| `sysctl_file` | `string` | no | `/etc/sysctl.d/99-torrent.conf` | Path of the managed sysctl drop-in | absolute safe path `^/[A-Za-z0-9._/-]+$` |
| `sysctl_settings` | `map(string)` | no | See table below | Kernel parameters to write and apply | every key `^[a-z0-9_.-]+$`; every value `^[A-Za-z0-9 _.,:-]*$` |
| `nftables_file` | `string` | no | `/etc/nftables.d/torrent-opt.nft` | Path of the managed nftables rules file | absolute safe path `^/[A-Za-z0-9._/-]+$` |
| `nftables_table` | `string` | no | `inet torrent_opt` | Name/family of the module-owned nftables table | `^(inet\|ip\|ip6\|arp\|bridge) [A-Za-z0-9_-]+$` (`netdev` excluded; template renders an `input` hook) |
| `rpc_allowed_cidrs` | `list(string)` | no | `["127.0.0.1/8", "192.168.0.0/24"]` | Source CIDRs permitted to reach the RPC port | non-empty list; every item valid via `can(cidrhost(c, 0))` |
| `enable_syn_rate_limit` | `bool` | no | `false` | Enable optional SYN rate limiting for the peer port | — |
| `ethtool_ring_rx` | `string` | no | `"max"` | Requested RX ring size (or `"max"`; preflight-checked) | `"max"` or `^[1-9][0-9]*$` |
| `ethtool_ring_tx` | `string` | no | `"max"` | Requested TX ring size (or `"max"`; preflight-checked) | `"max"` or `^[1-9][0-9]*$` |
| `ethtool_features` | `map(bool)` | no | `{gro=true, gso=true, tso=true, rx=true, tx=true, sg=true}` | NIC offload features to enable | keys subset of `gro,gso,tso,rx,tx,sg` |
| `ethtool_adaptive_coalescing` | `bool` | no | `true` | Enable adaptive RX/TX interrupt coalescing | — |
| `tc_qdisc` | `string` | no | `fq_codel` | Root qdisc to apply (`fq_codel` default; `fq` optional) | `contains(["fq_codel", "fq"], var.tc_qdisc)` |
| `compose_suggestion_path` | `string` | no | `./rendered/transmission-compose.suggested.yml` | Path of the advisory Compose file | safe path `^[A-Za-z0-9._/-]+$` |
| `suggested_network_mode` | `string` | no | `host` | Recommended container network mode in the suggestion | `contains(["host", "bridge"], var.suggested_network_mode)` |
| `suggested_nofile_soft` | `number` | no | `131072` | Recommended soft `nofile` ulimit | `1..1048576` |
| `suggested_nofile_hard` | `number` | no | `131072` | Recommended hard `nofile` ulimit | `1..1048576` |
| `suggested_log_max_size` | `string` | no | `10m` | Recommended Docker log rotation size | `^[0-9]+[kKmMgG]?$` |
| `suggested_log_max_file` | `number` | no | `3` | Recommended Docker log rotation file count | `1..100` |
| `render_settings_suggestion` | `bool` | no | `true` | Render and install the advisory Transmission daemon settings suggestion JSON file | — |
| `settings_suggestion_path` | `string` | no | `./rendered/transmission-settings.suggested.json` | Path of the advisory daemon settings suggestion file | safe path `^[A-Za-z0-9._/-]+$` |
| `daemon_settings_file` | `string` | no | `/opt/containers/transmission/data/settings.json` | Portainer-managed Transmission daemon settings file referenced in the suggestion; never read, modified, or output by Terraform | absolute safe path `^/[A-Za-z0-9._/-]+$` |
| `suggested_cache_size_mb` | `number` | no | `1024` | Suggested Transmission `cache-size-mb` value (current host has 512) | integer `64..65536` |
| `suggested_peer_limit_global` | `number` | no | `500` | Suggested Transmission `peer-limit-global` value (current host has 200) | integer `10..100000` |
| `suggested_peer_limit_per_torrent` | `number` | no | `100` | Suggested Transmission `peer-limit-per-torrent` value (current host has 50) | integer `5..5000` |
| `suggested_download_queue_size` | `number` | no | `10` | Suggested Transmission `download-queue-size` value (current host has 7) | integer `1..100` |

**Daemon settings suggestion payload:**

`templates/settings-suggestion.json.tftpl` renders valid JSON (`jsonencode`/`format`-safe values only) with this advisory structure:

```json
{
  "metadata": {
    "managed-by": "terraform",
    "environment": "prod",
    "project": "torrent-performance-optimization"
  },
  "advisory_only": true,
  "target_file": "/opt/containers/transmission/data/settings.json",
  "instructions": "Review these suggested Transmission daemon settings and apply them manually in Portainer; do not replace authentication, paths, or unrelated settings.",
  "suggested_settings": {
    "cache-size-mb": 1024,
    "download-queue-size": 10,
    "peer-limit-global": 500,
    "peer-limit-per-torrent": 100,
    "peer-port": 51414,
    "rpc-port": 9091
  }
}
```

The `peer-port` and `rpc-port` suggestions reuse the existing `var.peer_port` and `var.rpc_port` values so the daemon suggestion stays consistent with the nftables rules. The suggestion intentionally omits authentication, `rpc-*` credentials, paths, speed limits, encryption, and other security-preserving settings, and is never merged automatically. Because JSON has no comment syntax, required metadata is carried in the `metadata` object; the orchestrator's ownership detection is extended to recognize this JSON metadata shape for safe cleanup/rollback.

**Default `sysctl_settings`:**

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

**Variable-to-resource mapping:**

| Variable | Resource | Argument / use |
|----------|----------|----------------|
| `var.manage_sysctl`, `var.sysctl_file`, `var.sysctl_settings` | `local_file.sysctl`, `null_resource.host_apply` | Staged render + install/apply path |
| `var.manage_nftables`, `var.nftables_file`, `var.nftables_table`, `var.peer_port`, `var.rpc_port`, `var.rpc_allowed_cidrs`, `var.enable_syn_rate_limit` | `local_file.nftables`, `local_file.nftables_dropin`, `null_resource.host_apply` | Table template + systemd drop-in + live apply own table |
| `var.manage_ethtool`, `var.ethtool_*`, `var.manage_tc`, `var.tc_qdisc`, `var.interface` | `local_file.net_tune_script`, `local_file.net_tune_service`, `null_resource.host_apply` | Baked into `/usr/local/sbin/torrent-net-apply` + systemd unit |
| `var.render_compose_suggestion`, `var.compose_suggestion_path`, `var.suggested_*` | `local_file.compose_suggestion`, `null_resource.host_apply` | Staged render + install to advisory path |
| `var.render_settings_suggestion`, `var.settings_suggestion_path`, `var.daemon_settings_file`, `var.suggested_cache_size_mb`, `var.suggested_peer_limit_global`, `var.suggested_peer_limit_per_torrent`, `var.suggested_download_queue_size`, `var.peer_port`, `var.rpc_port` | `local_file.settings_suggestion`, `null_resource.host_apply` | Staged JSON render + install to advisory path; target path is rendered as metadata only and never read/written |
| `var.backup_existing` | `templates/host-apply.sh.tftpl` | Controls pre-change backup step |

## Resources to Provision

| # | Resource Type | Name | Key Arguments | Purpose |
|---|---------------|------|---------------|---------|
| 1 | `local_file` | `sysctl` (`count = var.manage_sysctl ? 1 : 0`) | `filename = "/var/lib/torrent-opt/rendered/99-torrent.conf"`, `content = templatefile(templates/sysctl.tftpl, ...)`, `file_permission = "0644"`, `directory_permission = "0755"` | Stage rendered sysctl drop-in with metadata header |
| 2 | `local_file` | `nftables` (`count = var.manage_nftables ? 1 : 0`) | `filename = "/var/lib/torrent-opt/rendered/torrent-opt.nft"`, `content = templatefile(templates/nftables.tftpl, ...)`, `file_permission = "0644"`, `directory_permission = "0755"` | Stage rendered nftables table (peer accept, RPC CIDR allow, optional SYN meter, metadata header) |
| 3 | `local_file` | `nftables_dropin` (`count = var.manage_nftables ? 1 : 0`) | `filename = "/var/lib/torrent-opt/rendered/10-torrent-opt.conf"`, `content = templatefile(templates/nftables-dropin.conf.tftpl, ...)`, `file_permission = "0644"` | Stage systemd drop-in for `nftables.service` that adds an `ExecStart` for `nftables_file` and orders `Before=docker.service` |
| 4 | `local_file` | `net_tune_script` (`count = (var.manage_ethtool \|\| var.manage_tc) ? 1 : 0`) | `filename = "/var/lib/torrent-opt/rendered/torrent-net-apply"`, `content = templatefile(templates/net-apply.sh.tftpl, ...)`, `file_permission = "0755"` | Stage ethtool/tc apply script for boot and runtime use |
| 5 | `local_file` | `net_tune_service` (`count = (var.manage_ethtool \|\| var.manage_tc) ? 1 : 0`) | `filename = "/var/lib/torrent-opt/rendered/torrent-net-apply.service"`, `content = templatefile(templates/net-apply.service.tftpl, ...)`, `file_permission = "0644"` | Stage systemd oneshot unit bound/ordered to `sys-subsystem-net-devices-<interface>.device` |
| 6 | `local_file` | `compose_suggestion` (`count = var.render_compose_suggestion ? 1 : 0`) | `filename = "/var/lib/torrent-opt/rendered/transmission-compose.suggested.yml"`, `content = templatefile(templates/compose-suggestion.yml.tftpl, ...)`, `file_permission = "0644"` | Stage advisory Compose override (network_mode, ulimits, log rotation, header) |
| 7 | `local_file` | `settings_suggestion` (`count = var.render_settings_suggestion ? 1 : 0`) | `filename = "/var/lib/torrent-opt/rendered/transmission-settings.suggested.json"`, `content = templatefile(templates/settings-suggestion.json.tftpl, ...)`, `file_permission = "0644"`, `directory_permission = "0755"` | Stage advisory Transmission daemon settings suggestion JSON with metadata, target path, instructions, and suggested performance-related key/value changes |
| 8 | `local_file` | `host_apply_script` | `filename = "/var/lib/torrent-opt/rendered/torrent-host-apply.sh"`, `content = templatefile(templates/host-apply.sh.tftpl, ...)`, `file_permission = "0755"` | Stage orchestrator script implementing `preflight`, `apply`, `rollback`, and state capture |
| 9 | `null_resource` | `preflight` | `triggers` map of rendered `content_sha256` values + all behavior-affecting inputs (including settings-suggestion inputs); `provisioner "local-exec"` runs `/var/lib/torrent-opt/rendered/torrent-host-apply.sh preflight` | Read-only validation before any host change (root, interface, sysctl keys/values, `nft -c -f`, table ownership, systemd/nftables availability, ethtool ring/features/coalescing support, tc availability, staged settings suggestion JSON validity via `jq`, final path safety) |
| 10 | `null_resource` | `apply` | `triggers` includes `null_resource.preflight.id` + rendered hashes + inputs; `provisioner "local-exec"` runs `/var/lib/torrent-opt/rendered/torrent-host-apply.sh apply` | Backup/snapshot, install to final paths, apply sysctl/nftables/ethtool/tc, enable persistence units/drop-in, install advisory Compose and settings suggestions, verify Docker tables intact, write `/var/lib/torrent-opt/state.json`, rollback on any failure |

**Orchestrator script behaviour (`host-apply.sh.tftpl`):**

- `preflight`: verify root (`id -u = 0`); verify interface exists/admin up; verify sysctl keys exist in `/proc/sys`; validate nft file with `nft -c -f`; fail on conflicting pre-existing `nftables_table` unless module marker file exists; check `nftables.service` unit exists and `systemctl is-enabled` is available; check `ethtool -g/-k/-c` capability against requested rings/features/adaptive coalescing; check `tc` and requested qdisc availability; when `render_settings_suggestion=true`, verify the staged JSON exists and parses with `jq -e`, and verify its target path is not a directory; verify final paths/parent directories safe. Non-zero exit on any failure with actionable messages.
- `apply`: snapshot current sysctl values, ethtool rings/features/coalescing, tc qdisc, service enable states, and Docker nftables tables/chains into `/var/lib/torrent-opt/snapshot.json`; create timestamped backups under `/var/backups/torrent-opt/<timestamp>/` when `backup_existing`; install staged files atomically (`install -m` to temp in destination dir + `mv`); apply `sysctl -p <installed sysctl file>`; install nftables drop-in under `/etc/systemd/system/nftables.service.d/10-torrent-opt.conf`, `systemctl daemon-reload`, `systemctl enable nftables.service` (enable only, never full reload while Docker runs), apply own table with `nft -f <installed nftables file>`; install `/usr/local/sbin/torrent-net-apply` + `/etc/systemd/system/torrent-net-apply.service`, `daemon-reload`, `systemctl enable torrent-net-apply.service`, run the script to apply ethtool/tc now; install Compose suggestion to `compose_suggestion_path` and settings suggestion to `settings_suggestion_path`; post-check Docker nftables tables/chains unchanged (excluding module table) and effective sysctl/ethtool/tc values; write `/var/lib/torrent-opt/state.json`. On any failure: restore backups, snapshot runtime values, service enable states, and table state in reverse order; exit non-zero. When `render_settings_suggestion=false`, remove a previously installed suggestion file only if it contains the module's JSON metadata markers; never touch `daemon_settings_file`.
- `rollback`: helper invoked internally and callable manually; restores previous files from latest backup (including the previous settings suggestion if it existed), sysctl values, removes module table, restores ethtool/tc from snapshot, disables/restores units if they did not exist before.
- Ownership detection: `file_is_module_owned` recognizes both the metadata header comment used by text/YAML files and the structured JSON `metadata` object used by `settings-suggestion.json`, so cleanup/backup logic safely handles the JSON suggestion without deleting operator-owned files at the same path.
- State JSON fields: `ethtool_ring_rx`, `ethtool_ring_tx` (numbers), `ethtool_applied`, `tc_qdisc_applied`, `nftables_service_enabled`, `net_tune_service_enabled`, `host_changes_applied`, plus `applied_at`/`module_version`.

**Template details:**

- `sysctl.tftpl` / `nftables.tftpl`: metadata header `# managed-by=terraform environment=prod project=torrent-performance-optimization`; sorted sysctl keys; nft template uses atomic replace preamble (`table <family> <name>` then `delete table ...` then full definition), allows peer port TCP/UDP, per-CIDR RPC accept (v4 and v6 rules generated separately), drops other RPC, optional per-source SYN meter when `enable_syn_rate_limit`; no `flush ruleset` anywhere.
- `net-apply.sh.tftpl`: `set -euo pipefail`; parses `ethtool -g` pre-set maximums when ring value is `"max"`; applies `ethtool -G`, `ethtool -K <feature> on/off`, `ethtool -C adaptive-rx/tx`, and `tc qdisc replace dev <iface> root <qdisc>`; validates values after applying.
- `net-apply.service.tftpl`: `[Unit] Description=Apply Transmission host network tuning`, `After=network-pre.target sys-subsystem-net-devices-${interface}.device`, `BindsTo=sys-subsystem-net-devices-${interface}.device`, `[Service] Type=oneshot`, `RemainAfterExit=yes`, `ExecStart=/usr/local/sbin/torrent-net-apply`, `[Install] WantedBy=multi-user.target sys-subsystem-net-devices-${interface}.device`.
- `nftables-dropin.conf.tftpl`: `[Unit]` ordering `Before=docker.service`; `[Service]` appends `ExecStart=/usr/sbin/nft -f <nftables_file>` without resetting the base `/etc/nftables.conf` command.
- `compose-suggestion.yml.tftpl`: header comments marking advisory; service `transmission` with `network_mode`, `ulimits.nofile.soft/hard`, `logging` json-file options, and a comment to remove published `ports`/preserve PUID/PGID; no `privileged`, no host PID.
- `settings-suggestion.json.tftpl`: valid JSON advisory wrapper with `metadata` (`managed-by=terraform`, `environment=prod`, `project=torrent-performance-optimization`), `advisory_only: true`, `target_file` (`/opt/containers/transmission/data/settings.json` by default), `instructions`, and `suggested_settings` containing only performance/consistency keys (`cache-size-mb`, `download-queue-size`, `peer-limit-global`, `peer-limit-per-torrent`, `peer-port`, `rpc-port`). Rendered values are numeric/boolean/string primitives from validated variables; no RPC credentials, password hashes, usernames, paths, or secret values are read or rendered.

## Output Values Design

Runtime values are read after apply from `/var/lib/torrent-opt/state.json` via `local.runtime_state = jsondecode(try(file("/var/lib/torrent-opt/state.json"), "{}"))`; runtime-dependent outputs set `depends_on = [null_resource.apply]` so they evaluate after the orchestrator writes state.

| Output | Source | Description |
|--------|--------|-------------|
| `sysctl_file_path` | `var.manage_sysctl ? var.sysctl_file : ""` | Path to the managed sysctl drop-in file |
| `sysctl_checksum` | `try(local_file.sysctl[0].content_sha256, "")` | SHA-256 checksum of rendered sysctl file |
| `nftables_file_path` | `var.manage_nftables ? var.nftables_file : ""` | Path to the managed nftables rules file |
| `nftables_checksum` | `try(local_file.nftables[0].content_sha256, "")` | SHA-256 checksum of rendered nftables file |
| `nftables_service_enabled` | `try(local.runtime_state.nftables_service_enabled, false)` | True when `nftables.service` is enabled and configured to load the module table at boot |
| `net_tune_script_path` | `local.net_tune_enabled ? "/usr/local/sbin/torrent-net-apply" : ""` | Path to managed ethtool/tc apply script |
| `net_tune_service_enabled` | `try(local.runtime_state.net_tune_service_enabled, false)` | True when `torrent-net-apply.service` is installed and enabled |
| `compose_suggestion_path` | `var.render_compose_suggestion ? var.compose_suggestion_path : ""` | Path to advisory Compose file |
| `compose_suggestion_checksum` | `try(local_file.compose_suggestion[0].content_sha256, "")` | SHA-256 checksum of suggested Compose file |
| `settings_suggestion_path` | `var.render_settings_suggestion ? var.settings_suggestion_path : ""` | Path to advisory Transmission daemon settings suggestion JSON, or empty when disabled |
| `settings_suggestion_checksum` | `try(local_file.settings_suggestion[0].content_sha256, "")` | SHA-256 checksum of the advisory settings suggestion JSON, or empty when disabled |
| `ethtool_ring_rx` | `try(local.runtime_state.ethtool_ring_rx, 0)` | Effective configured RX ring size |
| `ethtool_ring_tx` | `try(local.runtime_state.ethtool_ring_tx, 0)` | Effective configured TX ring size |
| `ethtool_applied` | `try(local.runtime_state.ethtool_applied, false)` | Whether ethtool settings were successfully applied |
| `tc_qdisc_applied` | `try(local.runtime_state.tc_qdisc_applied, "")` | Effective root qdisc on the interface |
| `host_changes_applied` | `try(local.runtime_state.host_changes_applied, false)` | True when all enabled host changes applied successfully |
| `managed_files` | `compact(concat(...))` of enabled final paths: sysctl file, nftables file, nftables drop-in `/etc/systemd/system/nftables.service.d/10-torrent-opt.conf`, script, systemd unit, compose suggestion, settings suggestion | All persistent files managed by the module (never includes `daemon_settings_file`, which is Portainer-managed) |

## Tagging Strategy

- No taggable cloud or Docker resources are managed by this module (initial scope changed from Docker provider to host-level local/null providers).
- Required metadata (`managed-by=terraform`, `environment=prod`, `project=torrent-performance-optimization`, from `local.required_metadata`) is rendered as a metadata header comment in every generated file where syntax permits:
  - sysctl: `# ...`
  - nftables: `# ...`
  - shell scripts: `# ...`
  - systemd unit/drop-in: `# ...`
  - advisory Compose YAML: `# ...`
  - advisory daemon settings JSON: structured `metadata` object (`managed-by`, `environment`, `project`) because JSON does not permit comments; the orchestrator recognizes this shape for ownership checks and cleanup
- No container labels are added by Terraform because the Transmission container remains Portainer-owned.

## Implementation Phases

1. **versions.tf** — Declare `required_version = ">= 1.6, < 2.0"` and pinned `hashicorp/local ~> 2.5`, `hashicorp/null ~> 3.2`; no provider/backend blocks.
2. **variables.tf** — Declare all 33 variables with explicit types, descriptions, defaults, and validation blocks from the Input Variables Design table (including settings-suggestion toggle/path/target and suggested daemon tuning values).
3. **templates/** — Create/update all eight templates listed under File Structure with metadata headers/objects, validated interpolation values, settings-suggestion JSON rendering, and the persistence/orchestration logic described above.
4. **main.tf** — Declare locals (`required_metadata`, `staging_dir`, `net_tune_enabled`, `runtime_state`, final paths, suggestion payload, `managed_files`), scoped `local_file` renders into `/var/lib/torrent-opt/rendered/` (including `settings_suggestion` with `count = var.render_settings_suggestion ? 1 : 0`), and ordered `null_resource.preflight` / `null_resource.apply` with triggers/local-exec provisioners that include settings-suggestion inputs, validation, installation, ownership detection, and cleanup.
5. **outputs.tf** — Declare all 17 outputs with descriptions, including `settings_suggestion_path` and `settings_suggestion_checksum`; include the settings suggestion in `managed_files`; set `depends_on = [null_resource.apply]` on runtime-state outputs.
6. **README.md** — Document module purpose, scope (Portainer-owned container and settings.json untouched/never read), usage example, inputs, outputs, requirements, persistence model, advisory settings-suggestion usage and manual merge guidance, and validation commands.

## Constraints from coding-style.md

- Terraform `>= 1.6, < 2.0`; providers pinned with `~>`; provider versions current enough for Terraform 1.17.3.
- `snake_case` Terraform identifiers, `kebab-case` file/resource names; no project prefix (context naming).
- Every variable and output must have `description`; every variable explicit `type`; validation blocks on constrained inputs (interfaces, paths, CIDRs, ports, qdisc names, sysctl keys/values).
- Never hardcode secrets, credentials, account IDs, or regions; no sensitive inputs/outputs needed for this module.
- No backend or provider block in the module; live root configuration supplies them (local state per context).
- No Docker/cloud taggable resources; required metadata rendered as header comments in generated files.
- No public exposure changes to Transmission beyond the approved nftables RPC restriction; Compose suggestion is advisory only and preserves PUID/PGID, no privileged mode.
- Daemon settings suggestion is advisory only: `/opt/containers/transmission/data/settings.json` is referenced as a target path string, never opened/read/modified, so RPC credentials and password hashes never enter Terraform state or outputs. Suggestions exclude authentication/security keys and preserve existing encryption/RPC auth; operator applies manually via Portainer.
- **Provider alignment**: `.infrakit/coding-style.md` has been updated to use `hashicorp/local ~> 2.5` and `hashicorp/null ~> 3.2` as the project providers; the `kreuzwerker/docker` provider is explicitly prohibited because Portainer owns the Transmission container.
- Validation commands use `terraform` because `tofu` is not installed on this host: `terraform -chdir=modules/transmission fmt -check`, `init -backend=false`, `validate`.

## Notes

### Known Challenges

- **nftables vs Docker on live host**: `/etc/nftables.conf` begins with `flush ruleset` and `nftables.service` is currently disabled. Plan avoids full `nft -f /etc/nftables.conf` during apply; enable only and load the module table via its own file. Systemd drop-in ordering `Before=docker.service` prevents boot-time flush after Docker rules are installed. Pre/post comparison of `nft list tables` must exclude the module table and fail/rollback on unexpected differences.
- **nftables table replacement**: live re-apply must atomically replace only `inet torrent_opt`; template uses the `table`/`delete table`/`table { ... }` preamble in one `nft -f` transaction.
- **Runtime output capture**: provisioner command output is not exposed by `null_resource`; orchestrator writes `/var/lib/torrent-opt/state.json`, outputs read it via `try(file(...))` + `jsondecode` with `depends_on = [null_resource.apply]`.
- **Backup ordering**: all final paths are rendered to staging first; the orchestrator backs up existing files before touching finals, so `local_file` cannot overwrite originals before backup.
- **"max" ring size**: `ethtool -G` handling of `"max"` varies; script resolves `"max"` from `ethtool -g` pre-set maximums and validates support during preflight.
- **Root privileges**: apply and preflight local-exec commands require Terraform to run as root or with passwordless sudo; preflight fails clearly if not root.
- **HCL validation vs host execution**: `terraform validate` verifies HCL/schema only; nftables syntax and shell logic are also validated at runtime in preflight. Implementation should add local static checks (`bash -n`, `nft -c -f` on rendered content) where possible before apply.
- **Resource metadata cannot use tags**: `local_file`/`null_resource` have no tag support, so required metadata is rendered as header comments in every generated host artifact (see `local.required_metadata`).
- **Teardown**: spec does not define destroy behavior; destroy removes Terraform state/staged render files, while installed host files/runtime settings remain unless a future update adds teardown.
- **Daemon settings path and secrets**: Do not use Terraform `file()`, `local_file.source`, or any data source against `/opt/containers/transmission/data/settings.json`; that would copy `rpc-password`/credentials into state and violate the spec. Only render the target path string and suggested non-sensitive keys. The suggestion is a JSON wrapper (not a drop-in settings file), so the operator must merge `suggested_settings` manually in Portainer (ideally with Transmission stopped or using its config reload) and keep RPC authentication, paths, PUID/PGID, encryption, speed limits, and unrelated values unchanged.
- **JSON metadata**: JSON does not allow comments, so the settings suggestion carries metadata in a top-level `metadata` object; ownership detection and cleanup must recognize both the text header and the JSON metadata shape. Validate rendered JSON with `jq -e` in preflight/static checks.
- **Settings suggestion defaults**: Defaults are intentionally conservative changes relative to the current host `/opt/containers/transmission/data/settings.json`: `cache-size-mb` 512→1024 (host has ~16 GB RAM), `peer-limit-global` 200→500, `peer-limit-per-torrent` 50→100, `download-queue-size` 7→10, with `peer-port`/`rpc-port` kept aligned to existing module variables (51414/9091). All suggested values are configurable; no automatic merge or restart occurs.

### Design Decisions

- Providers: `hashicorp/local` renders all artifacts into `/var/lib/torrent-opt/rendered/`; `hashicorp/null` (`null_resource`) orchestrates preflight and apply/rollback via a templated bash script.
- nftables boot persistence via a systemd drop-in for `nftables.service` that appends an `ExecStart` loading `nftables_file` and orders before Docker; `/etc/nftables.conf` is not modified.
- ethtool/tc persistence via `/usr/local/sbin/torrent-net-apply` + `torrent-net-apply.service`, enabled and started by the orchestrator, with WantedBy/BindsTo device integration.
- Advisory Compose file is installed to `compose_suggestion_path` but never applied; service remains Portainer-managed.
- Advisory daemon settings suggestion is installed to `settings_suggestion_path` (default `./rendered/transmission-settings.suggested.json`) as a JSON wrapper with `suggested_settings`, but `/opt/containers/transmission/data/settings.json` is never read or modified; the operator reviews and applies suggested keys in Portainer. The suggestion resource uses `count = var.render_settings_suggestion ? 1 : 0`, is included in triggers/managed files/rollback, and is removed on cleanup only when module metadata matches.
- All inputs have defaults; minimal usage is `module "transmission" { source = "./modules/transmission" }` with overrides only where host differs.
- Standard systemd-sysctl handles sysctl boot persistence; orchestrator applies immediately with `sysctl -p`.
