# Implementation Tasks: transmission

**Track**: `transmission-update-20261223-110423`
**Generated**: 2026-12-23
**Source Plan**: `.infrakit_tracks/tracks/transmission-update-20261223-110423/plan.md`

## Phase 1: variables.tf
- [x] T1.1: Declare variable `manage_traffic_shaping` (`bool`, optional, default `true`) with description; independent of `manage_tc`; owns root qdisc when enabled
- [x] T1.2: Declare variable `traffic_shaping_burst_mb` (`number`, optional, default `8`) with description and integer range validation `>= 1 && <= 8` aligned to current kernel TBF burst limits
- [x] T1.3: Declare variable `traffic_shaping_rate_kbit` (`number`, optional, default `256`) with description and integer range validation `>= 1 && <= 10000000`
- [x] T1.4: Declare variable `traffic_shaping_aggregate_rate_mbit` (`number`, optional, default `300`) with description and integer range validation `>= 1 && <= 100000`
- [x] T1.5: Declare variable `traffic_shaping_buckets` (`number`, optional, default `1024`) with description and integer range validation `>= 1 && <= 8192`
- [x] T1.6: Preserve all 33 existing variables, types, defaults, and validations unchanged

## Phase 2: templates/net-apply.sh.tftpl
- [x] T2.1: Add semantics for `MANAGE_TRAFFIC_SHAPING`, `MANAGE_TC`, `TC_QDISC`, `INTERFACE`, `PEER_PORT`, `TRAFFIC_SHAPING_BURST_MB`, `TRAFFIC_SHAPING_RATE_KBIT`, `TRAFFIC_SHAPING_AGGREGATE_RATE_MBIT`, and `TRAFFIC_SHAPING_BUCKETS` template parameters
- [x] T2.2: Implement the Option A root qdisc when shaping is enabled: `prio` with handle `1:`, 3 bands, default `priomap 0` values so non-matching traffic uses unshaped band `1:1`
- [x] T2.3: Install IPv4 TCP source-port classifier (`u32` or `flower`) on root `prio` matching `protocol ip`, TCP protocol 6, source port `peer_port`, targeting band `1:2`
- [x] T2.4: Install HTB qdisc on parent `1:2` handle `2:` with default class `2:1`; add HTB root class `2:1` with `rate` and `ceil` set to `traffic_shaping_aggregate_rate_mbit` Mbit/s
- [x] T2.5: Install `cls_flow` filter on parent `2:` hashing `keys dst` with `divisor = traffic_shaping_buckets` and `baseclass 2:100`
- [x] T2.6: Create per-bucket HTB classes `2:100` through `2:(100+buckets-1)` under `2:1` and attach one TBF leaf per bucket with `rate <rate_kbit>kbit`, `burst <burst_mb>mb`, and a bounded per-bucket `limit` to avoid unbounded memory use
- [x] T2.7: Use batched `tc -batch` or equivalent efficient installation for the ~1024 bucket classes/TBF leaves and use deterministic rebuild/replace behavior for idempotent apply
- [x] T2.8: Implement effective burst/state verification in the script: check root qdisc kind/hierarchy, filter presence, HTB aggregate rate, expected bucket/TBF count, and effective TBF burst matching requested `burst_mb * 1048576` bytes; fail clearly on mismatch
- [x] T2.9: Add boot/persistence guard marker check (`/var/lib/torrent-opt/...`) so the installed persistence script does not reapply the shaper after explicit disable/destroy; remove marker in shaping-disabled/destroy paths
- [x] T2.10: When `manage_traffic_shaping=false`, apply plain `tc_qdisc` root only if `manage_tc=true`; otherwise leave root qdisc to caller/cleanup handling and preserve existing ethtool behavior
- [x] T2.11: Implement failure cleanup/restore fallback in the script so partial shaper installation does not leave a broken or stale hierarchy; preserve metadata header and `set -euo pipefail`

## Phase 3: templates/host-apply.sh.tftpl
- [x] T3.1: Pass shaping template inputs (`manage_traffic_shaping`, `manage_tc`, `tc_qdisc`, `interface`, `peer_port`, all `traffic_shaping_*` values) and define shaping marker/state paths under `/var/lib/torrent-opt/`
- [x] T3.2: Extend read-only preflight to require `tc` when shaping is enabled even if `manage_tc=false`, and verify required in-tree tc qdisc/classifier capabilities (`sch_prio`, `sch_htb`, `sch_tbf`, `cls_flow`, and chosen match classifier `cls_u32`/`cls_flower`) without mutating the host
- [x] T3.3: Validate all shaping values in shell preflight/guards with safe integer/range checks aligned to Terraform validation; verify marker path is not a directory and required interface exists/is usable
- [x] T3.4: Snapshot the effective root qdisc kind before shaping apply and preserve the original pre-shaper root qdisc record across module re-applies (do not overwrite origin with module-owned `prio` shaper)
- [x] T3.5: Capture previous shaping marker/state and existing managed files in transactional snapshots so failure rollback can restore prior runtime state
- [x] T3.6: During apply, create/update the shaper guard marker when shaping is enabled, install rendered script/service, and restart `torrent-net-apply.service` so ethtool/tc/shaper settings are applied
- [x] T3.7: Verify runtime shaper state after apply (root `prio`, source-port match filter to band `1:2`, HTB aggregate cap, expected bucket/TBF count, effective per-bucket TBF burst matching requested MB in bytes) and verify plain `tc_qdisc` state when shaping is disabled
- [x] T3.8: Extend rollback path to remove module-owned shaper hierarchy and restore the recorded pre-apply/pre-shaper root qdisc (with safe replace/delete fallback) on any apply failure
- [x] T3.9: Implement disabled-shaping cleanup during normal apply: when `manage_traffic_shaping=false` and module shaper marker/state exists, remove marker and shaper hierarchy, reapply `tc_qdisc` if `manage_tc=true`, otherwise restore recorded pre-shaper root qdisc
- [x] T3.10: Extend `verify_cleanup_state` to confirm marker absence and expected effective root qdisc after shaping disable, without touching unrelated host nftables/Docker state or daemon settings
- [x] T3.11: Extend runtime state JSON with `traffic_shaping_applied` and internal pre-shaper root qdisc/shaping metadata needed for disable/destroy; keep `tc_qdisc_applied` reporting effective root qdisc when `manage_tc=true || manage_traffic_shaping=true` and empty when both are disabled
- [x] T3.12: Add idempotent `destroy` subcommand to `host-apply.sh` that requires root, removes shaping guard marker, removes shaper hierarchy, restores recorded pre-shaper root qdisc (or kernel default when no record exists and current root is module shaper), updates state JSON flags/fields to disabled, and logs outcomes clearly

## Phase 4: main.tf
- [x] T4.1: Update `locals.net_tune_enabled` to `var.manage_ethtool || var.manage_tc || var.manage_traffic_shaping`
- [x] T4.2: Pass all new shaping inputs and derived values into `templatefile(...)` arguments for `local_file.net_tune_script` and `local_file.host_apply_script`
- [x] T4.3: Update `local.apply_triggers` to include `manage_traffic_shaping`, `traffic_shaping_burst_mb`, `traffic_shaping_rate_kbit`, `traffic_shaping_aggregate_rate_mbit`, `traffic_shaping_buckets`, and updated rendered script content hashes while preserving existing triggers
- [x] T4.4: Ensure `managed_files` includes `net-apply` script/unit whenever `net_tune_enabled` is true (now including shaping) and never includes `/opt/containers/transmission/data/settings.json`
- [x] T4.5: Add static `null_resource.destroy_traffic_shaping` with fixed triggers, `depends_on = [local_file.host_apply_script, null_resource.apply]`, and destroy-time `local-exec` command invoking `/var/lib/torrent-opt/rendered/torrent-host-apply.sh destroy` without referencing other resources in destroy provisioner
- [x] T4.6: Preserve provider/backend absence, existing `local_file` resources for sysctl/nftables/ethtool/compose/settings suggestions, and existing preflight/apply wiring semantics

## Phase 5: outputs.tf
- [x] T5.1: Add output `traffic_shaping_applied` (`bool`) with description and value `try(local.runtime_state.traffic_shaping_applied, false)` plus `depends_on = [null_resource.apply]`
- [x] T5.2: Preserve all 17 existing outputs and ensure `tc_qdisc_applied`/`host_changes_applied`/`managed_files` semantics reflect shaping integration as specified

## Phase 6: Validation
- [x] T6.1: Run `terraform fmt -check -recursive` in `modules/transmission` and fix formatting
- [x] T6.2: Run isolated `terraform init -backend=false` and `terraform validate` in a temporary copy (or otherwise backend-free isolated setup) and confirm success
- [x] T6.3: Generate a Terraform plan using `/tmp/opencode/*.tfplan` or other non-`.tf` output; ensure no `newplan.tf` binary plan artifact exists in the module
- [x] T6.4: Render templates and run `bash -n` on rendered `torrent-net-apply`, `torrent-host-apply.sh`, and other rendered shell scripts
- [x] T6.5: Validate rendered nftables with `nft -c -f` and rendered advisory settings JSON with `jq -e`; confirm settings suggestion still excludes Transmission speed-limit keys and daemon settings isolation remains intact
- [x] T6.6: Test rendered shaping tc command syntax/capability in an isolated network namespace where possible (including root `prio`, source-port filter, HTB aggregate, `cls_flow` buckets, per-bucket TBF leaves, and effective burst verification) without mutating the live host during validation
- [x] T6.7: Verify live apply validation gate as appropriate: schema validation, plan acceptance/apply checks, post-apply state/output verification, idempotent re-apply, and disabled-shaping/destroy cleanup paths (with root privileges as required), keeping live host changes only for intentional apply validation
- [x] T6.8: Correct hexadecimal tc bucket handles to cover the entire `cls_flow` target range (`2:100..2:4ff` for 1024 buckets), verify contiguous handle coverage in scripts, and validate real traffic classification/shaping in a network namespace (no HTB direct-queue bypass, burst/queue enforcement, non-peer traffic unshaped), then re-apply live

## Phase 7: Documentation and InfraKit artifacts
- [x] T7.1: Update `modules/transmission/README.md` with the 5 new inputs (including `1..8` burst range/default `8`), `traffic_shaping_applied` output, Option A static tc architecture, matching scope, each documented limitation, boot persistence, disable/rollback/destroy cleanup/restoration behavior, and validation commands
- [x] T7.2: Update `modules/transmission/.infrakit_context.md` to reflect the traffic-shaping addition and current module state
- [x] T7.3: Append the update record to `modules/transmission/.infrakit_changelog.md`
- [x] T7.4: After implementation and validation pass, mark completed tasks in this file, update `.infrakit_tracks/tracks.md` track status as appropriate, and complete manual README acceptance before marking the track `✅ done`
