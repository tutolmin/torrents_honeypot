# Implementation Plan: transmission

## Summary

Extend the existing `modules/transmission` Terraform module with static Linux `tc` egress traffic shaping for IPv4 Transmission peer traffic. A new `manage_traffic_shaping` toggle (default `true`) builds an isolated two-stage hierarchy on `interface` (`enp3s0`): a root `prio` qdisc keeps non-Transmission traffic unshaped, while IPv4 TCP traffic with source port `peer_port` (51414) enters an HTB aggregate class capped at `traffic_shaping_aggregate_rate_mbit` (default 300 Mbit/s); `cls_flow` hashes destination IPv4 into `traffic_shaping_buckets` (default 1024) HTB classes, each with a TBF token bucket (`burst` = `traffic_shaping_burst_mb` default 8 MB, validated `1..8`; `rate` = `traffic_shaping_rate_kbit` default 256 kbit/s). No helper daemon, eBPF, custom kernel module, or persistent per-IP state is used.

The existing `torrent-net-apply` script/unit adds shaping to boot/interface persistence; `host-apply.sh` gains read-only preflight capability checks, transactional snapshot/apply/verify/rollback, disable cleanup, root-qdisc restoration, and a destroy-time host cleanup path. Existing advisory Compose/daemon settings suggestions, nftables/sysctl/ethtool behavior, and Portainer ownership remain unchanged.

## Infrastructure Context

| Property | Value |
|----------|-------|
| **Track** | `transmission-update-20261223-110423` |
| **Cloud Provider** | On-prem / bare metal (single Docker host) — from context.md |
| **Module Directory** | `./modules/transmission/` |
| **Spec** | `.infrakit_tracks/tracks/transmission-update-20261223-110423/spec.md` |
| **Environment** | prod (single host) |

## Tech Stack

| Component | Version |
|-----------|---------|
| Terraform | `>= 1.6, < 2.0` (installed 1.17.3) |
| Provider: local | `hashicorp/local ~> 2.5` |
| Provider: null | `hashicorp/null ~> 3.2` |
| Host tc | iproute2 `tc` (installed `/usr/sbin/tc`), kernel in-tree modules |

## Provider Schema Verification

No new Terraform resource types or provider arguments are introduced. The module continues to use the previously verified schemas from the existing module plan (upstream provider docs):

| Resource | Verified arguments | Verified attributes |
|----------|--------------------|---------------------|
| `local_file` | Required: `filename`; optional: `content`, `file_permission`, `directory_permission` | `content_sha256`, `id` |
| `null_resource` | Optional: `triggers`; supports `provisioner "local-exec"` including `when = destroy` | `id` |

Provider/backend blocks remain absent; the live root configuration supplies them.

## File Structure

```text
modules/transmission/
├── main.tf                           # locals, staged renders, preflight/apply/destroy null_resources
├── variables.tf                      # 38 input variables (33 existing + 5 shaping)
├── outputs.tf                        # 18 outputs (17 existing + traffic_shaping_applied)
├── versions.tf                       # Terraform/provider constraints (unchanged)
├── README.md                         # update docs for shaping, limitations, cleanup/destroy
├── rendered/                         # staging installs from local_file (runtime, not committed)
└── templates/
    ├── sysctl.tftpl
    ├── nftables.tftpl
    ├── net-apply.sh.tftpl            # add static shaper apply/verify/guard
    ├── net-apply.service.tftpl
    ├── nftables-dropin.conf.tftpl
    ├── compose-suggestion.yml.tftpl
    ├── settings-suggestion.json.tftpl
    └── host-apply.sh.tftpl           # add preflight/snapshot/apply/rollback/cleanup/destroy for shaper
```

Internal staging remains `/var/lib/torrent-opt/rendered/`; runtime state remains `/var/lib/torrent-opt/state.json`. Add internal shaping guard/pre-shaper state under `/var/lib/torrent-opt/` (see Design Decisions).

## Input Variables Design

| Variable | Type | Required | Default | Description | Validation |
|----------|------|----------|---------|-------------|------------|
| `interface` | `string` | no | `enp3s0` | Host network interface tuned with ethtool, tc, and traffic shaping | `^[A-Za-z0-9_.-]{1,15}$` |
| `peer_port` | `number` | no | `51414` | BitTorrent peer port; also the IPv4 TCP source port matched by the shaper | integer `1..65535` |
| `rpc_port` | `number` | no | `9091` | Transmission RPC port restricted to allowed source CIDRs | integer `1..65535` |
| `manage_sysctl` | `bool` | no | `true` | Render and apply host sysctl tuning | — |
| `manage_nftables` | `bool` | no | `true` | Render and apply module-owned nftables table and boot persistence | — |
| `manage_ethtool` | `bool` | no | `true` | Apply ethtool ring size, offload, and coalescing settings | — |
| `manage_tc` | `bool` | no | `true` | Set plain root tc qdisc when traffic shaping is disabled | — |
| `manage_traffic_shaping` | `bool` | no | `true` | Enable static tc egress traffic shaping for Transmission IPv4 peer traffic; independent of `manage_tc`; fails over to plain `tc_qdisc` semantics when false | — |
| `render_compose_suggestion` | `bool` | no | `true` | Render and install advisory Compose file for Portainer | — |
| `backup_existing` | `bool` | no | `true` | Back up existing managed files before changing them | — |
| `sysctl_file` | `string` | no | `/etc/sysctl.d/99-torrent.conf` | Managed sysctl drop-in path | absolute safe path `^/[A-Za-z0-9._/-]+$` |
| `sysctl_settings` | `map(string)` | no | 16 tuned keys | Kernel parameters to write/apply | key `^[a-z0-9_.-]+$`; value safe chars |
| `nftables_file` | `string` | no | `/etc/nftables.d/torrent-opt.nft` | Managed nftables rules path | absolute safe path |
| `nftables_table` | `string` | no | `inet torrent_opt` | Module-owned nftables table | `^(inet\|ip\|ip6\|arp\|bridge) [A-Za-z0-9_-]+$` |
| `rpc_allowed_cidrs` | `list(string)` | no | `["127.0.0.1/8", "192.168.0.0/24"]` | RPC source CIDRs | non-empty valid CIDRs |
| `enable_syn_rate_limit` | `bool` | no | `false` | Optional SYN rate limit for peer port | — |
| `ethtool_ring_rx` | `string` | no | `max` | Requested RX ring size or `max` | `max` or positive integer |
| `ethtool_ring_tx` | `string` | no | `max` | Requested TX ring size or `max` | `max` or positive integer |
| `ethtool_features` | `map(bool)` | no | `{gro,gso,tso,rx,tx,sg = true}` | NIC offload features | keys subset of allowed six |
| `ethtool_adaptive_coalescing` | `bool` | no | `true` | Adaptive RX/TX coalescing | — |
| `tc_qdisc` | `string` | no | `fq_codel` | Plain root qdisc used when shaping is disabled | `fq_codel` or `fq` |
| `compose_suggestion_path` | `string` | no | `./rendered/transmission-compose.suggested.yml` | Advisory Compose path | safe relative/absolute path chars |
| `suggested_network_mode` | `string` | no | `host` | Advisory network mode | `host` or `bridge` |
| `suggested_nofile_soft` | `number` | no | `131072` | Advisory soft nofile | integer `1..1048576` |
| `suggested_nofile_hard` | `number` | no | `131072` | Advisory hard nofile | integer `1..1048576` |
| `suggested_log_max_size` | `string` | no | `10m` | Advisory log max size | `^[0-9]+[kKmMgG]?$` |
| `suggested_log_max_file` | `number` | no | `3` | Advisory log max file count | integer `1..100` |
| `render_settings_suggestion` | `bool` | no | `true` | Render/install advisory daemon settings suggestion | — |
| `settings_suggestion_path` | `string` | no | `./rendered/transmission-settings.suggested.json` | Advisory settings suggestion path | safe path chars |
| `daemon_settings_file` | `string` | no | `/opt/containers/transmission/data/settings.json` | Portainer-managed settings target; never read/modified | absolute safe path |
| `suggested_cache_size_mb` | `number` | no | `1024` | Suggested `cache-size-mb` | integer `64..65536` |
| `suggested_peer_limit_global` | `number` | no | `500` | Suggested `peer-limit-global` | integer `10..100000` |
| `suggested_peer_limit_per_torrent` | `number` | no | `100` | Suggested `peer-limit-per-torrent` | integer `5..5000` |
| `suggested_download_queue_size` | `number` | no | `10` | Suggested `download-queue-size` | integer `1..100` |
| `traffic_shaping_burst_mb` | `number` | no | `8` | Per-hash-bucket initial token-bucket burst in MB; constrained to current kernel TBF limit | integer `1..8` |
| `traffic_shaping_rate_kbit` | `number` | no | `256` | Per-bucket sustained rate in kbit/s after burst | integer `1..10000000` |
| `traffic_shaping_aggregate_rate_mbit` | `number` | no | `300` | Aggregate ceiling in Mbit/s for all shaped Transmission traffic | integer `1..100000` |
| `traffic_shaping_buckets` | `number` | no | `1024` | Fixed destination-IPv4 hash bucket count; collisions share bucket state | integer `1..8192` |

**Variable-to-resource mapping (new/changed):**

| Variable | Resource / Template | Argument / use |
|----------|---------------------|----------------|
| `var.manage_traffic_shaping`, `var.traffic_shaping_*`, `var.interface`, `var.peer_port` | `local_file.net_tune_script`, `local_file.host_apply_script`, `null_resource.prefight/apply`, `null_resource.destroy_traffic_shaping` | Rendered static tc commands, triggers, preflight checks, snapshot/cleanup/destroy behavior |
| `var.manage_traffic_shaping` | `locals.net_tune_enabled` | Include shaping in `(manage_ethtool \|\| manage_tc \|\| manage_traffic_shaping)` so script/unit persist while shaping is enabled |
| `var.manage_traffic_shaping`, `var.tc_qdisc`, `var.manage_tc` | `host-apply.sh`, `net-apply.sh` | When shaping enabled, shaping owns root qdisc; `tc_qdisc` applies only when shaping disabled; disable restores `tc_qdisc` if `manage_tc` enabled else recorded pre-shaper root qdisc |

## Traffic Shaping Design (Static tc)

**Traffic classification:** IPv4 TCP egress on `var.interface` with source port `var.peer_port`. No IPv6 classification (IPv6 disabled), no RPC-port matching, no shaping for non-matching traffic. Outbound Transmission connections using ephemeral source ports are not matched (accepted limitation per spec).

**Hierarchy:**

1. Root qdisc: `tc qdisc replace dev <iface> root handle 1: prio bands 3 priomap 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0`.
   - Band `1:1` is the default unshaped path for all non-matching traffic; no rate-shaping qdisc is attached.
   - Band `1:2` is the shaping path.
2. Filter on root `prio`: protocol IPv4, TCP protocol 6, source port `peer_port`, `flowid 1:2` (use `u32`/`flower` standard classifier; verify availability in preflight).
3. Shaping aggregate: `tc qdisc replace dev <iface> parent 1:2 handle 2: htb default 1`; HTB root class `2:1` with `rate`/`ceil` = `traffic_shaping_aggregate_rate_mbit` Mbit/s; this caps all shaped Transmission traffic combined while leaving band `1:1` outside the cap.
4. Hash buckets: `cls_flow` filter on parent `2:` hashing `keys dst divisor <traffic_shaping_buckets> baseclass 2:100` (class IDs allocated from `2:100` through `2:(100+buckets-1)`; max 8291 fits 16-bit classid). Create bucket HTB classes under `2:1` for classification/scheduling and attach one TBF leaf per bucket with `rate <traffic_shaping_rate_kbit>kbit burst <traffic_shaping_burst_mb>mb limit <bounded queue limit>`, where `burst` MB is restricted to `1..8` so the current kernel accepts the effective value exactly.
5. Non-matching traffic traverses band `1:1` untouched; matching traffic hashes by destination IPv4 into one bucket and shares that bucket's token bucket with colliding peer IPs.
6. Use `tc -batch` (or equivalent batched command stream) to install the ~1024 bucket classes/TBF leaves efficiently; keep per-bucket TBF queue `limit` small/bounded to avoid memory blowup across buckets.
7. Idempotency: rebuild/replace root hierarchy deterministically on apply when triggers change or drift; existing TBF token state naturally refills at sustained rate and resets on reboot/service restart (no persistent per-IP state, no 24 h reset).

**Persistence script (`net-apply.sh.tftpl`):**
- When `manage_traffic_shaping=true`, apply function builds the hierarchy above; when `false`, applies plain `tc_qdisc` only if `manage_tc=true` and otherwise leaves/restores root as handled by orchestrator cleanup.
- Boot/interface reappearance via existing `torrent-net-apply.service` re-runs the script; shaping is reinstalled at boot. Burst state is kernel-only and resets on reboot/restart (accepted).
- Guard against boot reapplication after `terraform destroy`: generated script checks root-owned shaping guard marker before applying shaping; destroy/disable cleanup removes marker.
- Script verifies effective root qdisc is `prio` with shaping hierarchy when enabled, or `tc_qdisc` when disabled, and fails clearly on mismatch.

## Resources to Provision

| # | Resource Type | Name | Key Arguments | Purpose |
|---|---------------|------|---------------|---------|
| 1 | `local_file` | `sysctl` | unchanged; `count = var.manage_sysctl ? 1 : 0` | Stage sysctl drop-in |
| 2 | `local_file` | `nftables` | unchanged; `count = var.manage_nftables ? 1 : 0` | Stage module nftables table |
| 3 | `local_file` | `nftables_dropin` | unchanged; `count = var.manage_nftables ? 1 : 0` | Stage nftables systemd drop-in |
| 4 | `local_file` | `net_tune_script` | `count = local.net_tune_enabled ? 1 : 0`; template args include `manage_traffic_shaping`, `traffic_shaping_burst_mb`, `traffic_shaping_rate_kbit`, `traffic_shaping_aggregate_rate_mbit`, `traffic_shaping_buckets`, `peer_port` | Stage `/var/lib/torrent-opt/rendered/torrent-net-apply` with ethtool + plain tc + shaper logic |
| 5 | `local_file` | `net_tune_service` | `count = local.net_tune_enabled ? 1 : 0`; unchanged unit template | Stage `torrent-net-apply.service` for boot/interface persistence |
| 6 | `local_file` | `compose_suggestion` | unchanged | Stage advisory Compose suggestion |
| 7 | `local_file` | `settings_suggestion` | unchanged | Stage advisory daemon settings suggestion JSON |
| 8 | `local_file` | `host_apply_script` | template args add `manage_traffic_shaping` and `traffic_shaping_*`; command interface `preflight\|apply\|rollback\|destroy` | Stage orchestrator with shaper preflight/snapshot/apply/verify/cleanup/rollback/destroy |
| 9 | `null_resource` | `preflight` | `triggers = local.apply_triggers` includes new shaping inputs and updated script hashes; `local-exec preflight` | Read-only validation before host changes |
| 10 | `null_resource` | `apply` | `triggers` merge includes preflight id, script hashes, shaping inputs; `local-exec apply` | Transactional snapshot/install/apply/verify/state/rollback |
| 11 | `null_resource` | `destroy_traffic_shaping` | Static triggers (must not change on normal re-apply); `depends_on = [local_file.host_apply_script, null_resource.apply]`; `provisioner "local-exec" { when = "destroy" command = "/bin/bash '/var/lib/torrent-opt/rendered/torrent-host-apply.sh' destroy" }` | On real `terraform destroy`, actively remove shaper and restore pre-shaper root qdisc while staged script still exists |

**`locals` changes (`main.tf`):**
- `net_tune_enabled = var.manage_ethtool || var.manage_tc || var.manage_traffic_shaping`.
- `apply_triggers` includes `manage_traffic_shaping` and all four `traffic_shaping_*` inputs; keeps existing triggers unchanged otherwise.
- `managed_files` includes net-tune script/unit whenever `net_tune_enabled` (now also shaping); no new declarative file resource for shaper state (runtime marker/state internal).
- No changes to provider/backend blocks or settings suggestion rendering.

**Orchestrator (`host-apply.sh.tftpl`) changes:**
- Variables: `MANAGE_TRAFFIC_SHAPING`, `TRAFFIC_SHAPING_BURST_MB`, `TRAFFIC_SHAPING_RATE_KBIT`, `TRAFFIC_SHAPING_AGGREGATE_RATE_MBIT`, `TRAFFIC_SHAPING_BUCKETS`; shaping marker/state paths.
- **Preflight:** require `tc` when `MANAGE_TRAFFIC_SHAPING=true` even if `MANAGE_TC=false`; generalize kernel module availability checks to verify required in-tree modules for static shaper (`sch_prio`, `sch_htb`, `sch_tbf`, `cls_flow`, and chosen match classifier `cls_u32` or `cls_flower`); verify marker path is not a directory; ensure numeric inputs are safe integers (Terraform validation plus shell guards). No host mutation.
- **Snapshot/capture:** capture pre-existing root qdisc kind when either `NET_TUNE_ENABLED`/`MANAGE_TC`/`MANAGE_TRAFFIC_SHAPING` true. Persist the effective pre-shaper root qdisc kind (do not overwrite stored pre-shaper origin with module's own `prio` shaper on re-apply). Capture previous shaping state/marker for transactional rollback; record previous installed net-apply script/service via existing managed-files snapshot.
- **Apply:** install script/service, create shaper guard marker when shaping enabled, restart `torrent-net-apply.service` so script installs shaper (and ethtool/tc), verify shaper runtime state (root `prio`, top filter, HTB aggregate class, expected bucket/TBF count for configured buckets), verify plain tc state when shaping disabled, write state JSON including `traffic_shaping_applied` and internal pre-shaper root qdisc record. On any failure invoke existing rollback path, extending `revert-runtime.sh` to restore pre-apply root qdisc; if pre-existing root was module shaper, restore previous script/hierarchy or fall back to recorded root behavior consistently.
- **Disable cleanup:** if `MANAGE_TRAFFIC_SHAPING != true` and shaper marker/state indicates module shaping, remove marker, remove shaper hierarchy; if `MANAGE_TC=true` ensure `tc_qdisc` is root; else restore recorded pre-shaper root qdisc via safe `tc qdisc replace/del` strategy; verify no module shaper marker remains. Never touch unrelated host nftables/Docker state.
- **Verify cleanup:** check marker absent and effective root qdisc matches expected state when shaping disabled; include in `verify_cleanup_state`.
- **State JSON:** add `"traffic_shaping_applied": true/false`; include internal `"traffic_shaping_pre_root_qdisc"` (and marker/applied flag) for disable/destroy restore. Output `traffic_shaping_applied` reads current state. Keep `tc_qdisc_applied` reporting effective root qdisc when `MANAGE_TC=true || MANAGE_TRAFFIC_SHAPING=true` (e.g., `prio` while shaping active; empty when both disabled).
- **Destroy command (`host-apply.sh destroy`):** root check; idempotently remove shaping guard marker; remove shaper hierarchy/restore recorded pre-shaper root qdisc (or kernel default root delete if no pre-record and current root is module shaper); update state JSON flags to false/clean shaping fields; log clearly. Must not require Terraform resources or read/modify daemon settings. Called via destroy-time `local-exec`; guard command is safe if never applied/no marker.

**Terraform lifecycle details:**
- `null_resource.destroy_traffic_shaping` must not be replaced by normal input changes (static triggers); destroy provisioner uses only a static path/self per Terraform destroy-provisioner restrictions. `depends_on` ensures it is destroyed before staged `torrent-host-apply.sh` and while staged script exists.
- If `manage_traffic_shaping=false`, destroy cleanup remains idempotent (no marker/state -> no-op) and normal apply cleanup handles active shaping from a previous apply.
- Keep `local_file.host_apply_script` and `local_file.net_tune_script` content hashes in preflight/apply triggers as existing pattern.

## Output Values Design

| Output | Source | Description |
|--------|--------|-------------|
| `sysctl_file_path` | unchanged `var.manage_sysctl ? var.sysctl_file : ""` | Existing |
| `sysctl_checksum` | unchanged `try(local_file.sysctl[0].content_sha256, "")` | Existing |
| `nftables_file_path` | unchanged | Existing |
| `nftables_checksum` | unchanged | Existing |
| `nftables_service_enabled` | unchanged runtime state | Existing |
| `net_tune_script_path` | unchanged `local.net_tune_enabled ? local.net_tune_script_path : ""` | Existing, now also non-empty when shaping enabled |
| `net_tune_service_enabled` | unchanged runtime state | Existing |
| `compose_suggestion_path` | unchanged | Existing |
| `compose_suggestion_checksum` | unchanged | Existing |
| `settings_suggestion_path` | unchanged | Existing |
| `settings_suggestion_checksum` | unchanged | Existing |
| `ethtool_ring_rx` | unchanged runtime state | Existing |
| `ethtool_ring_tx` | unchanged runtime state | Existing |
| `ethtool_applied` | unchanged runtime state | Existing |
| `tc_qdisc_applied` | runtime state `tc_qdisc_applied` (effective root qdisc when tc or shaping enabled) | Existing semantics preserved/extended for shaping |
| `host_changes_applied` | runtime state | Existing; includes shaping verification |
| `managed_files` | `local.managed_files` | Existing; net-tune script/unit now included when shaping enabled; never daemon settings file |
| `traffic_shaping_applied` | `try(local.runtime_state.traffic_shaping_applied, false)` with `depends_on = [null_resource.apply]` | True when shaper hierarchy is installed and verified for matching IPv4 Transmission traffic |

## Tagging Strategy

No cloud/Docker taggable resources exist. Required metadata (`managed-by=terraform`, `environment=prod`, `project=torrent-performance-optimization`) remains rendered as metadata header comments in every generated text/YAML/shell/systemd file and as the structured `metadata` object in the advisory JSON suggestion. New script/unit content retains the metadata header. Runtime shaping marker/state files are internal root-owned state, not persistent user-facing artifacts; no Docker labels or daemon settings changes are introduced.

## Implementation Phases

1. **`variables.tf`** — Add 5 variables (`manage_traffic_shaping`, `traffic_shaping_burst_mb`, `traffic_shaping_rate_kbit`, `traffic_shaping_aggregate_rate_mbit`, `traffic_shaping_buckets`) with descriptions, types, defaults, and validations (including `traffic_shaping_burst_mb` range `1..8` aligned to current kernel limits); keep existing 33 unchanged.
2. **`templates/net-apply.sh.tftpl`** — Add static tc shaper build/verify logic, root prio + match filter + HTB aggregate + `cls_flow` bucket mapping + per-bucket TBF leaves, boot guard marker check, conditional plain `tc_qdisc` behavior when shaping disabled, and failure cleanup/restore fallback.
3. **`templates/host-apply.sh.tftpl`** — Extend preflight tc/module/classifier checks; snapshot pre-shaper root qdisc and shaping marker state; apply/verify shaper; rollback restore; disable cleanup; state JSON fields; `tc_qdisc_applied` effective root behavior; add `destroy` subcommand that removes shaper, removes persistence marker, and restores pre-shaper root qdisc.
4. **`main.tf`** — Update `net_tune_enabled`, template args, `apply_triggers`, trigger/dependency wiring, and add static `null_resource.destroy_traffic_shaping` with destroy-time `local-exec` and `depends_on`.
5. **`outputs.tf`** — Add `traffic_shaping_applied` output with description and `depends_on`; preserve existing outputs and `managed_files` semantics.
6. **Validation** — Run `terraform fmt -check -recursive`; isolated copy `terraform init -backend=false` + `terraform validate`; render plan and validate rendered shell templates with `bash -n`; `nft -c -f` rendered nft; `jq -e` rendered settings suggestion; test/render shaper commands for syntax/capability in a safe isolated network namespace where possible (do not mutate host during planning/validation); ensure no `newplan.tf` binary artifacts remain in module.
7. **`README.md` and InfraKit artifacts** — Document new inputs/outputs, static tc architecture, limitations (IPv4-only, source-port only, hash-bucket collision sharing, token-bucket refill/no 24 h state), disable/destroy cleanup/restore behavior, and updated validation commands. Update `.infrakit_context.md`, append `.infrakit_changelog.md`, and mark tasks/track only after apply validation and README acceptance.

## Constraints from coding-style.md

- Terraform `>= 1.6, < 2.0`; `hashicorp/local ~> 2.5` and `hashicorp/null ~> 3.2`; no provider/backend blocks.
- Every variable/output has explicit `description`; every variable explicit `type`; validations on constrained inputs.
- `snake_case` Terraform identifiers; kebab-case conventional host artifact names as existing.
- Never hardcode secrets; never read/write `/opt/containers/transmission/data/settings.json`; settings suggestion remains advisory only.
- Required metadata headers in generated text/scripts/systemd files; JSON metadata object unchanged.
- No custom kernel module/helper/eBPF; standard in-tree tc only; no public exposure changes; preserve Docker nftables coexistence.
- Validation gate (`terraform fmt -check`, isolated `init -backend=false`, `validate`) required before completion.

## Notes

### Known Challenges

- **Static tc burst parameter limits:** On the current kernel/iproute2 (6.12/6.15), the TBF implementation accepts burst values up to 8 MB (`8,388,608` bytes) exactly at 256 kbit/s; values above the kernel ceiling (~8.79 MB) wrap/clamp to unintended effective bursts (e.g., 10 MB becomes ~1.69 MB). Therefore `traffic_shaping_burst_mb` is validated to `1..8` with default `8`, and preflight/apply verification must confirm the effective tc burst matches the requested value in bytes for the configured buckets. Reject out-of-range values through variable validation and fail clearly if runtime verification mismatches. Do not add helper/eBPF/custom module to work around kernel limits.
- **Hash bucket collisions:** fixed `cls_flow` bucket count intentionally shares token state among colliding destination IPs; no dynamic per-IP classes. Ensure bucket base class IDs do not overflow 16-bit classid (max 8192 + base 100 safe).
- **Memory/queue bounds:** per-bucket TBF `limit` must be bounded so ~1024 queues cannot accumulate multi-GB backlog; token burst is not queue memory.
- **Low-rate TBF/HTB clamping vs HTB bucket class:** HTB bucket classes must not pre-throttle the TBF burst; use HTB only for classification/aggregate parent scheduling, TBF leaves for per-bucket token bucket. Validate exact tc class/leaf behavior in an isolated namespace before applying.
- **Pre-existing root qdisc restore:** record pre-shaper root qdisc kind and ensure cleanup/destroy restores it without treating our own `prio` shaper as the origin on re-apply; use safe supported qdisc replacement/deletion fallback.
- **Terraform destroy-time provisioner limits:** destroy-time `local-exec` cannot reference other resources; use static staged script path and ensure `depends_on` orders its destruction before the script local_file. Static triggers prevent accidental cleanup on normal apply/replacement.
- **Boot persistence after destroy:** final installed `torrent-net-apply` script remains unless removed; guard marker check prevents it from reapplying shaper after destroy. Update README and cleanup accordingly.
- **Root privileges:** apply/preflight/destroy require root; run Terraform as root/with sudo as existing module.
- **Existing module apply path:** do not create plan output as `modules/transmission/newplan.tf`; use `/tmp` non-`.tf` path for plan files.

### Design Decisions

- Use Option A from spec: `prio` default isolation + HTB aggregate + `cls_flow` hash buckets + per-bucket TBF leaves; static tc only.
- Keep `tc_qdisc`/`manage_tc` behavior for shape-disabled mode; shaping is independent (`manage_traffic_shaping` default true) and owns root when enabled.
- Integrate shaping into existing `torrent-net-apply` and `host-apply.sh` rather than new services/scripts; include shaping in `net_tune_enabled`.
- Add runtime guard marker and state fields for shaper ownership/pre-shaper root qdisc; no per-IP/persistent burst state.
- Add static destroy-time cleanup resource to actively remove shaper and restore pre-shaper root qdisc; idempotent no-op when marker/state absent.
- Keep advisory Compose/settings suggestions and all Portainer-owned artifacts untouched.
