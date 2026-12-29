# Quick-Fix Plan: transmission

## Requirement

The Portainer-managed Transmission container is the primary service on the single 16 GB Docker host. Increase the resources and priority recommended for it and tune its daemon cache so it is more responsive, while keeping the module advisory-only and leaving the live container and `settings.json` untouched by Terraform.

## Assumptions

- Target module inferred from repository context: `modules/transmission/` (no explicit module directory was supplied; only `modules/transmission` matches the requirement).
- Host has 16 GB RAM, 8 CPU cores, and a single host interface; other containers and the OS still need headroom. Defaults are sized for roughly half of host memory for the container ceiling and one quarter for the daemon cache, and remain configurable.
- The module stays advisory for the container and daemon configuration: it renders/installs guideline artifacts only. The operator applies the Compose suggestion and merges the settings suggestion manually in Portainer; no Docker provider or live `settings.json` mutation is introduced.
- Transmission 4.1.1 is running on the host. Its live `settings.json` uses the existing kebab-case format (`cache-size-mb`, `peer-limit-global`, etc.), so the suggestion keeps kebab-case keys for consistency. Transmission 4.1.1 does accept the legacy kebab-case keys while transitioning to snake_case.
- `suggested_mem_reservation_mb` should not exceed `suggested_mem_limit_mb` (defaults: 4096 <= 8192); both are validated individually as integers because the module supports Terraform >= 1.6.
- Docker Compose resource attributes are advisory hints for the Portainer stack. `cpu_shares`, `blkio_config.weight`, and `oom_score_adj` are relative/best-effort controls and do not impose hard CPU or I/O caps.
- Existing sysctl, nftables, ethtool, tc, and traffic-shaping behavior is unchanged; this fix targets the daemon cache and container resource/priority guidance.
- Existing uncommitted workspace changes and live host state are preserved.

## Infrastructure Context

| Property | Value |
|----------|-------|
| **Track** | `transmission-quickfix-20261228-154155` |
| **Cloud Provider** | On-prem / bare metal (single Docker host) |
| **Module Directory** | `modules/transmission/` |
| **New or Update** | amend existing |

## Provider Schema Verification

Registry access to `registry.terraform.io` documentation pages returned HTTP 404 in this environment, so the canonical schema docs were verified from the official `hashicorp/terraform-provider-local` and `hashicorp/terraform-provider-null` repository docs (the same generated schema content).

- `local_file` (hashicorp/local): required `filename`; optional `content`, `content_base64`, `sensitive_content` (deprecated), `source`, `file_permission`, `directory_permission`; read-only `content_sha256`, `content_base64sha256`, `content_md5`, `content_sha1`, `content_sha512`, `id`. Existing resource arguments match the schema; no new resource or argument is added.
- `null_resource` (hashicorp/null): optional `triggers` (map of string); read-only `id`. Existing `triggers` maps match the schema.
- Docker Compose service fields verified at `docs.docker.com/reference/compose-file/container-spec/` and `.../services/`: `mem_limit` (byte value string), `mem_reservation` (byte value string), `cpu_shares` (integer relative CPU weight), `blkio_config.weight` (integer 10–1000, default 500), `oom_score_adj` (integer -1000–1000). Byte units support `m`/`mb`, `g`/`gb`, etc.
- Transmission settings verified at `transmission/transmission` tag `4.1.1` docs (camel/snake `cache_size_mib`, peer and queue settings) and `4.0.6` docs for legacy kebab-case `cache-size-mb`; the host’s live `settings.json` confirms the legacy key is in use.

## Input Variables Design

| Variable | Type | Required | Default | Description | Validation |
|----------|------|----------|---------|-------------|------------|
| `suggested_cache_size_mb` | `number` | no | `4096` (was `1024`) | Suggested Transmission `cache-size-mb` value in the advisory daemon settings suggestion. 4096 MiB uses ~25% of a 16 GB host for disk-I/O batching; tune down if storage/other workloads need memory, and note larger caches can hold more unwritten data if the daemon crashes. | Integer `64..65536` (unchanged) |
| `suggested_mem_limit_mb` | `number` | no | `8192` | Recommended Docker Compose `mem_limit` for the advisory Transmission service, in MB (byte-value rendered as `<n>m`). Caps container memory at half the 16 GB host so the OS and other containers retain headroom. | Integer `512..65536` |
| `suggested_mem_reservation_mb` | `number` | no | `4096` | Recommended Docker Compose `mem_reservation` for the advisory Transmission service, in MB (soft memory guarantee under host pressure; keep <= `suggested_mem_limit_mb`). | Integer `256..65536` |
| `suggested_cpu_shares` | `number` | no | `2048` | Recommended Docker Compose `cpu_shares` relative CPU weight for Transmission; Docker’s default is 1024, so 2048 gives it roughly twice the relative CPU share of default-weight containers without a hard cap. | Integer `2..262144` |
| `suggested_blkio_weight` | `number` | no | `1000` | Recommended Docker Compose `blkio_config.weight` for relative block-I/O priority; default Compose value is 500, range 10–1000. | Integer `10..1000` |
| `suggested_oom_score_adj` | `number` | no | `-500` | Recommended Docker Compose `oom_score_adj` for Transmission; lower values make it less likely to be OOM-killed under host memory pressure. | Integer `-1000..1000` |

## Resources to Provision

No new Terraform resources are added. Existing `local_file` resources remain and only their template content/arguments change. All existing resource arguments are verified against the provider schemas above.

| # | Resource Type | Name | Key Arguments (verified) | Purpose |
|---|---------------|------|--------------------------|---------|
| 1 | `local_file` | `compose_suggestion` | `filename`, `content = templatefile(...)`, `file_permission = "0644"`, `directory_permission = "0755"` | Render advisory Compose file with memory limit/reservation, CPU weight, block-I/O weight, and OOM priority in addition to existing network/ulimits/logging guidance. |
| 2 | `local_file` | `settings_suggestion` | `filename`, `content = templatefile(...)`, `file_permission = "0644"`, `directory_permission = "0755"` | Existing advisory settings JSON now renders the updated `cache-size-mb` default (4096) through `suggested_cache_size_mb`. |
| 3 | `null_resource` | `preflight` / `apply` | `triggers = local.apply_triggers` (map of string) | Existing content-loading and trigger wiring ensures new Compose/settings content triggers preflight/apply; add new variables to `local.apply_triggers`. |

### Modified Files

| File | Change |
|------|--------|
| `modules/transmission/variables.tf` | Raise `suggested_cache_size_mb` default/description to 4096 and document the tradeoff; add the five new validated Compose resource variables. |
| `modules/transmission/templates/compose-suggestion.yml.tftpl` | Add `mem_limit`, `mem_reservation`, `cpu_shares`, `blkio_config.weight`, and `oom_score_adj` under the Transmission service with comments explaining advisory relative controls; preserve host networking, ulimits, logging, and metadata header. |
| `modules/transmission/templates/settings-suggestion.json.tftpl` | No structural change required; verify it renders `cache-size-mb` from `suggested_cache_size_mb` (now 4096 by default) and keeps advisory-only/secret-free schema. |
| `modules/transmission/main.tf` | Pass new variables into `local_file.compose_suggestion` template args; extend `local.apply_triggers` with the new variable values so plan/apply diffs and triggers reflect changes. |
| `modules/transmission/README.md` | Document the new defaults, Compose fields, 16 GB host sizing rationale, memory/cache tradeoff, and manual Portainer apply steps (Compose suggestion and settings merge/reload). |
| `modules/transmission/.infrakit_context.md` | Record the new inputs, resource hint fields, and updated cache default. |
| `modules/transmission/.infrakit_changelog.md` | Append quick-fix entry for track `transmission-quickfix-20261228-154155`. |

## Output Values Design

No new or changed outputs are required. Existing `compose_suggestion_path`, `compose_suggestion_checksum`, `settings_suggestion_path`, and `settings_suggestion_checksum` automatically reflect the changed template content; `managed_files` remains unchanged.

| Output | Source | Description |
|--------|--------|-------------|
| _(none)_ | — | Existing outputs unchanged |

## Tagging & Security

- Every generated text artifact retains the required metadata header (`managed-by=terraform`, `environment=prod`, `project=torrent-performance-optimization`); JSON keeps structured metadata.
- No secrets, credentials, RPC keys, or account/region identifiers are added; the module remains advisory-only and does not read or modify `/opt/containers/transmission/data/settings.json` or the Transmission container.
- All new inputs are numeric with explicit validation ranges, preventing YAML/JSON injection. `mem_limit`/`mem_reservation` render as validated numeric byte strings; `oom_score_adj` accepts negative values by validated integer.
- Advisory Compose suggestions still do not enable `privileged` mode, host PID, or new ports; existing RPC/firewall restrictions remain unchanged.
- Defaults are conservative for a 16 GB host (8 GiB limit, 4 GiB reservation, 4 GiB daemon cache) and leave OS/other-service headroom; documentation calls out the larger-cache data-loss tradeoff and tells the operator to review before applying in Portainer.
- No new provider/backend blocks; provider pins remain `~>` in `versions.tf`; no hardcoded secrets or state files committed.

## Validation Plan

- Run `tofu -chdir=modules/transmission fmt -check`, isolated `tofu init -backend=false`, and `tofu validate` (use `terraform` with an isolated clean init/provider mirror if OpenTofu cannot resolve providers; report which validator ran and do not mark done unless validation passes).
- Verify rendered `transmission-compose.suggested.yml` is valid YAML and contains the new resource keys with expected defaults; verify rendered `transmission-settings.suggested.json` is valid JSON with `cache-size-mb: 4096`, `advisory_only: true`, metadata intact, and no credentials/secret keys.
- Check `terraform plan`/validation diffs show changed content only for the expected `local_file` resources/triggers; no unintended changes to nftables/sysctl/ethtool/tc templates.
- Apply the updated module locally if safe, inspect staged/installed advisory artifacts, and confirm `host-apply.sh preflight` succeeds without touching the live container or `settings.json`; run `bash -n` on generated scripts if any shared template remains unchanged.
- Update `.infrakit_tracks/tracks.md` for `transmission-quickfix-20261228-154155` to `✅ done` only after validation passes and artifacts are updated.
