# Implementation Tasks: transmission

**Track**: `transmission-20261222-144513`
**Generated**: 2026-12-22
**Source Plan**: `.infrakit_tracks/tracks/transmission-20261222-144513/plan.md`

## Phase 1: versions.tf
- [x] T1.1: Write `terraform {}` block with `required_version = ">= 1.6, < 2.0"` from plan.md
- [x] T1.2: Write `required_providers {}` block pinning `local` (`hashicorp/local`, `~> 2.5`) and `null` (`hashicorp/null`, `~> 3.2`); no `provider` or `backend` block

## Phase 2: variables.tf
- [x] T2.1: Declare variable `interface` (type: `string`, required: no, default: `"enp3s0"`) with description and `^[A-Za-z0-9_.-]{1,15}$` validation
- [x] T2.2: Declare variable `peer_port` (type: `number`, required: no, default: `51414`) with description and `1..65535` validation
- [x] T2.3: Declare variable `rpc_port` (type: `number`, required: no, default: `9091`) with description and `1..65535` validation
- [x] T2.4: Declare variable `manage_sysctl` (type: `bool`, required: no, default: `true`) with description
- [x] T2.5: Declare variable `manage_nftables` (type: `bool`, required: no, default: `true`) with description
- [x] T2.6: Declare variable `manage_ethtool` (type: `bool`, required: no, default: `true`) with description
- [x] T2.7: Declare variable `manage_tc` (type: `bool`, required: no, default: `true`) with description
- [x] T2.8: Declare variable `render_compose_suggestion` (type: `bool`, required: no, default: `true`) with description
- [x] T2.9: Declare variable `backup_existing` (type: `bool`, required: no, default: `true`) with description
- [x] T2.10: Declare variable `sysctl_file` (type: `string`, required: no, default: `"/etc/sysctl.d/99-torrent.conf"`) with description and absolute safe path validation `^/[A-Za-z0-9._/-]+$`
- [x] T2.11: Declare variable `sysctl_settings` (type: `map(string)`, required: no, default: 16-key tuned map from plan.md) with description and key/value validation (`^[a-z0-9_.-]+$` / `^[A-Za-z0-9 _.,:-]*$`)
- [x] T2.12: Declare variable `nftables_file` (type: `string`, required: no, default: `"/etc/nftables.d/torrent-opt.nft"`) with description and absolute safe path validation
- [x] T2.13: Declare variable `nftables_table` (type: `string`, required: no, default: `"inet torrent_opt"`) with description and table pattern validation `^(inet|ip|ip6|arp|bridge) [A-Za-z0-9_-]+$` (`netdev` excluded because the module renders an `input` hook chain)
- [x] T2.14: Declare variable `rpc_allowed_cidrs` (type: `list(string)`, required: no, default: `["127.0.0.1/8", "192.168.0.0/24"]`) with description and non-empty valid-CIDR validation
- [x] T2.15: Declare variable `enable_syn_rate_limit` (type: `bool`, required: no, default: `false`) with description
- [x] T2.16: Declare variable `ethtool_ring_rx` (type: `string`, required: no, default: `"max"`) with description and `"max"` or positive integer validation
- [x] T2.17: Declare variable `ethtool_ring_tx` (type: `string`, required: no, default: `"max"`) with description and `"max"` or positive integer validation
- [x] T2.18: Declare variable `ethtool_features` (type: `map(bool)`, required: no, default: `{gro=true, gso=true, tso=true, rx=true, tx=true, sg=true}`) with description and key-subset validation
- [x] T2.19: Declare variable `ethtool_adaptive_coalescing` (type: `bool`, required: no, default: `true`) with description
- [x] T2.20: Declare variable `tc_qdisc` (type: `string`, required: no, default: `"fq_codel"`) with description and `fq_codel`/`fq` validation
- [x] T2.21: Declare variable `compose_suggestion_path` (type: `string`, required: no, default: `"./rendered/transmission-compose.suggested.yml"`) with description and safe path validation
- [x] T2.22: Declare variable `suggested_network_mode` (type: `string`, required: no, default: `"host"`) with description and `host`/`bridge` validation
- [x] T2.23: Declare variable `suggested_nofile_soft` (type: `number`, required: no, default: `131072`) with description and `1..1048576` validation
- [x] T2.24: Declare variable `suggested_nofile_hard` (type: `number`, required: no, default: `131072`) with description and `1..1048576` validation
- [x] T2.25: Declare variable `suggested_log_max_size` (type: `string`, required: no, default: `"10m"`) with description and rotation-size validation `^[0-9]+[kKmMgG]?$`
- [x] T2.26: Declare variable `suggested_log_max_file` (type: `number`, required: no, default: `3`) with description and `1..100` validation

## Phase 3: templates/
- [x] T3.1: Create `templates/sysctl.tftpl` rendering sorted sysctl drop-in with `# managed-by=terraform environment=prod project=torrent-performance-optimization` header
- [x] T3.2: Create `templates/nftables.tftpl` rendering atomic-replace module table (`table`/`delete table`/table definition) with peer TCP/UDP accept, RPC allow rules per CIDR (v4/v6), default RPC drop, optional SYN rate-limit meter, metadata header, and no `flush ruleset`
- [x] T3.3: Create `templates/net-apply.sh.tftpl` for `/usr/local/sbin/torrent-net-apply` with `set -euo pipefail`, metadata header, `"max"` ring resolution from `ethtool -g`, `ethtool -G`, `ethtool -K`, `ethtool -C`, `tc qdisc replace`, and post-apply validation
- [x] T3.4: Create `templates/net-apply.service.tftpl` defining oneshot `torrent-net-apply.service` with metadata header, `After=network-pre.target sys-subsystem-net-devices-<interface>.device`, `BindsTo=sys-subsystem-net-devices-<interface>.device`, `RemainAfterExit=yes`, `ExecStart=/usr/local/sbin/torrent-net-apply`, and `WantedBy=multi-user.target sys-subsystem-net-devices-<interface>.device`
- [x] T3.5: Create `templates/nftables-dropin.conf.tftpl` defining `nftables.service` drop-in with metadata header, `Before=docker.service`, and appended `ExecStart=/usr/sbin/nft -f <nftables_file>`
- [x] T3.6: Create `templates/compose-suggestion.yml.tftpl` rendering advisory Compose override with metadata header, `network_mode`, `nofile` ulimits, json-file log rotation options, PUID/PGID and published-ports migration comments; no privileged mode or host PID
- [x] T3.7: Create `templates/host-apply.sh.tftpl` orchestrator implementing `preflight`, `apply`, and `rollback` behaviours, snapshot/backup, atomic install, Docker nftables table verification, rollback on failure, and `/var/lib/torrent-opt/state.json` output per plan.md

## Phase 4: main.tf
- [x] T4.1: Write `locals` block defining `required_metadata` (`managed-by=terraform`, `environment=prod`, `project=torrent-performance-optimization`), `staging_dir = "/var/lib/torrent-opt/rendered"`, `net_tune_enabled`, `runtime_state` (jsondecode state file), final paths, and `managed_files`
- [x] T4.2: Write `local_file.sysctl` (`count = var.manage_sysctl ? 1 : 0`) staging rendered sysctl drop-in to `/var/lib/torrent-opt/rendered/99-torrent.conf` (`file_permission = "0644"`, `directory_permission = "0755"`)
- [x] T4.3: Write `local_file.nftables` (`count = var.manage_nftables ? 1 : 0`) staging rendered nftables table to `/var/lib/torrent-opt/rendered/torrent-opt.nft` (`file_permission = "0644"`)
- [x] T4.4: Write `local_file.nftables_dropin` (`count = var.manage_nftables ? 1 : 0`) staging `nftables.service` drop-in to `/var/lib/torrent-opt/rendered/10-torrent-opt.conf` (`file_permission = "0644"`)
- [x] T4.5: Write `local_file.net_tune_script` (`count = (var.manage_ethtool || var.manage_tc) ? 1 : 0`) staging apply script to `/var/lib/torrent-opt/rendered/torrent-net-apply` (`file_permission = "0755"`)
- [x] T4.6: Write `local_file.net_tune_service` (`count = (var.manage_ethtool || var.manage_tc) ? 1 : 0`) staging unit to `/var/lib/torrent-opt/rendered/torrent-net-apply.service` (`file_permission = "0644"`)
- [x] T4.7: Write `local_file.compose_suggestion` (`count = var.render_compose_suggestion ? 1 : 0`) staging advisory Compose file to `/var/lib/torrent-opt/rendered/transmission-compose.suggested.yml` (`file_permission = "0644"`)
- [x] T4.8: Write `local_file.host_apply_script` staging orchestrator to `/var/lib/torrent-opt/rendered/torrent-host-apply.sh` (`file_permission = "0755"`)
- [x] T4.9: Write `null_resource.preflight` with `triggers` map of rendered `content_sha256` values plus behavior-affecting inputs and `local-exec` running `/var/lib/torrent-opt/rendered/torrent-host-apply.sh preflight`
- [x] T4.10: Write `null_resource.apply` with `triggers` including `null_resource.preflight.id`, rendered hashes, and inputs, plus `local-exec` running `/var/lib/torrent-opt/rendered/torrent-host-apply.sh apply`

## Phase 5: outputs.tf
- [x] T5.1: Declare output `sysctl_file_path` sourced from `var.manage_sysctl ? var.sysctl_file : ""`
- [x] T5.2: Declare output `sysctl_checksum` sourced from `try(local_file.sysctl[0].content_sha256, "")`
- [x] T5.3: Declare output `nftables_file_path` sourced from `var.manage_nftables ? var.nftables_file : ""`
- [x] T5.4: Declare output `nftables_checksum` sourced from `try(local_file.nftables[0].content_sha256, "")`
- [x] T5.5: Declare output `nftables_service_enabled` sourced from `try(local.runtime_state.nftables_service_enabled, false)` with `depends_on = [null_resource.apply]`
- [x] T5.6: Declare output `net_tune_script_path` sourced from `local.net_tune_enabled ? "/usr/local/sbin/torrent-net-apply" : ""`
- [x] T5.7: Declare output `net_tune_service_enabled` sourced from `try(local.runtime_state.net_tune_service_enabled, false)` with `depends_on = [null_resource.apply]`
- [x] T5.8: Declare output `compose_suggestion_path` sourced from `var.render_compose_suggestion ? var.compose_suggestion_path : ""`
- [x] T5.9: Declare output `compose_suggestion_checksum` sourced from `try(local_file.compose_suggestion[0].content_sha256, "")`
- [x] T5.10: Declare output `ethtool_ring_rx` sourced from `try(local.runtime_state.ethtool_ring_rx, 0)` with `depends_on = [null_resource.apply]`
- [x] T5.11: Declare output `ethtool_ring_tx` sourced from `try(local.runtime_state.ethtool_ring_tx, 0)` with `depends_on = [null_resource.apply]`
- [x] T5.12: Declare output `ethtool_applied` sourced from `try(local.runtime_state.ethtool_applied, false)` with `depends_on = [null_resource.apply]`
- [x] T5.13: Declare output `tc_qdisc_applied` sourced from `try(local.runtime_state.tc_qdisc_applied, "")` with `depends_on = [null_resource.apply]`
- [x] T5.14: Declare output `host_changes_applied` sourced from `try(local.runtime_state.host_changes_applied, false)` with `depends_on = [null_resource.apply]`
- [x] T5.15: Declare output `managed_files` sourced from `local.managed_files` describing all persistent files managed by the module

## Phase 6: README.md
- [x] T6.1: Document all 26 input variables in a table (name, type, required, default, description)
- [x] T6.2: Document all 15 output values in a table (name, description)
- [x] T6.3: Add a usage example showing the module call with minimum required configuration
- [x] T6.4: Document module purpose, Portainer-owned container scope, provider requirements, persistence model, and local validation commands (`terraform fmt -check`, `init -backend=false`, `validate`)

## Phase 7: Advisory Transmission daemon settings suggestion
- [x] T7.1: Declare variables `render_settings_suggestion` (`bool`, default `true`), `settings_suggestion_path` (`string`, default `./rendered/transmission-settings.suggested.json`, safe relative/absolute path validation), `daemon_settings_file` (`string`, default `/opt/containers/transmission/data/settings.json`, absolute safe path validation; advisory only, never read/modified), `suggested_cache_size_mb` (`number`, default `1024`, integer `64..65536`), `suggested_peer_limit_global` (`number`, default `500`, integer `10..100000`), `suggested_peer_limit_per_torrent` (`number`, default `100`, integer `5..5000`), and `suggested_download_queue_size` (`number`, default `10`, integer `1..100`) with descriptions
- [x] T7.2: Create `templates/settings-suggestion.json.tftpl` rendering valid advisory JSON with structured `metadata` (`managed-by=terraform`, `environment=prod`, `project=torrent-performance-optimization`), `advisory_only: true`, `target_file=${daemon_settings_file}`, manual-merge `instructions`, and `suggested_settings` containing only `cache-size-mb`, `download-queue-size`, `peer-limit-global`, `peer-limit-per-torrent`, `peer-port`, and `rpc-port` (using `var.peer_port`/`var.rpc_port`); no credentials/secrets
- [x] T7.3: Add `local_file.settings_suggestion` with `count = var.render_settings_suggestion ? 1 : 0`, `filename = "/var/lib/torrent-opt/rendered/transmission-settings.suggested.json"`, `content = templatefile("${path.module}/templates/settings-suggestion.json.tftpl", ...)`, `file_permission = "0644"`, `directory_permission = "0755"`
- [x] T7.4: Wire settings-suggestion template arguments, rendered hash, and input variables into `local.apply_triggers`, `null_resource.preflight`, `null_resource.apply`, and `local_file.host_apply_script` `templatefile(...)` arguments
- [x] T7.5: Extend `templates/host-apply.sh.tftpl` with `SETTINGS_SUGGESTION_TARGET`/`RENDER_SETTINGS_SUGGESTION`, staged JSON preflight (`jq -e`, not a directory), install to `settings_suggestion_path` on apply, include in managed targets/snapshot/backup/rollback, extend `file_is_module_owned` to recognize the JSON `metadata` object, and remove module-owned suggestion file when `render_settings_suggestion=false`; never open or modify `daemon_settings_file`
- [x] T7.6: Add outputs `settings_suggestion_path` (`var.render_settings_suggestion ? var.settings_suggestion_path : ""`) and `settings_suggestion_checksum` (`try(local_file.settings_suggestion[0].content_sha256, "")`) with descriptions; include the suggestion path in `local.managed_files` only when enabled (never include `daemon_settings_file`)
- [x] T7.7: Update `modules/transmission/README.md` for new inputs/outputs, settings suggestion behavior/usage, metadata/cleanup semantics, manual Portainer merge guidance, and security note that `settings.json` is never read or modified and RPC credentials never enter state
- [x] T7.8: Validate `terraform fmt -check -recursive`, isolated `terraform init -backend=false` + `validate`, render/inspect the suggestion JSON with `jq -e`, run `bash -n` on rendered scripts, and confirm unchanged inputs remain idempotent
