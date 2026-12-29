# Implementation Tasks: transmission

**Track**: `transmission-quickfix-20261228-154155`
**Generated**: 2026-12-28
**Source Plan**: `.infrakit_tracks/tracks/transmission-quickfix-20261228-154155/plan.md`

## Phase 1: Variables (`variables.tf`)

- [x] T1.1: Update `suggested_cache_size_mb` default from `1024` to `4096` and update its description/validation text to explain the 16 GB host cache allocation and crash data-loss tradeoff.
- [x] T1.2: Add `suggested_mem_limit_mb` (`number`, default `8192`, integer `512..65536`) with description for advisory Compose `mem_limit`.
- [x] T1.3: Add `suggested_mem_reservation_mb` (`number`, default `4096`, integer `256..65536`) with description for advisory Compose `mem_reservation` (keep <= mem limit).
- [x] T1.4: Add `suggested_cpu_shares` (`number`, default `2048`, integer `2..262144`) with description for relative CPU weight.
- [x] T1.5: Add `suggested_blkio_weight` (`number`, default `1000`, integer `10..1000`) with description for relative block-I/O weight.
- [x] T1.6: Add `suggested_oom_score_adj` (`number`, default `-500`, integer `-1000..1000`) with description for OOM killer preference.

## Phase 2: Compose Suggestion Template (`templates/compose-suggestion.yml.tftpl`)

- [x] T2.1: Add `mem_limit: ${mem_limit_mb}m` and `mem_reservation: ${mem_reservation_mb}m` with advisory comments under `services.transmission`.
- [x] T2.2: Add `cpu_shares: ${cpu_shares}`, `blkio_config.weight: ${blkio_weight}`, and `oom_score_adj: ${oom_score_adj}` with advisory comments, preserving existing `network_mode`, `ulimits`, `logging`, and metadata header.

## Phase 3: Settings Suggestion Template (`templates/settings-suggestion.json.tftpl`)

- [x] T3.1: Verify `cache-size-mb` renders from `suggested_cache_size_mb` (default 4096), keep advisory instructions/metadata/performance keys, and do not add credentials or change the read-only `settings.json` contract.

## Phase 4: Main (`main.tf`)

- [x] T4.1: Pass `mem_limit_mb`, `mem_reservation_mb`, `cpu_shares`, `blkio_weight`, and `oom_score_adj` into `local_file.compose_suggestion` templatefile arguments.
- [x] T4.2: Add the five new variable values to `local.apply_triggers` (keeping existing `compose_rendered` and `settings_suggestion_rendered` hashes and existing variable triggers).

## Phase 5: Unchanged Interface Files (`versions.tf`, `outputs.tf`)

- [x] T5.1: Confirm `versions.tf` provider/Terraform pins require no change and `outputs.tf` needs no new outputs; existing suggestion path/checksum outputs already expose the updated artifact hashes.

## Phase 6: Documentation and Artifacts

- [x] T6.1: Update `modules/transmission/README.md` inputs/outputs/scope/security notes with the 16 GB host sizing rationale, new Compose fields, cache tradeoff, and manual Portainer application guidance.
- [x] T6.2: Update `modules/transmission/.infrakit_context.md` input table, resources/outputs summary, and change notes for the new variables and advisory Compose fields.
- [x] T6.3: Append a quick-fix entry to `modules/transmission/.infrakit_changelog.md` for track `transmission-quickfix-20261228-154155`.

## Phase 7: Validation and Completion

- [x] T7.1: Run `tofu -chdir=modules/transmission fmt -check`, isolated `tofu init -backend=false`, and `tofu validate` (or `terraform` with clean/offline provider mirror); fix any failures before proceeding.
- [x] T7.2: Render/compose-check the updated templates: parse Compose YAML with PyYAML (or equivalent), verify the new fields/defaults; parse settings JSON and verify `cache-size-mb: 4096`, metadata, `advisory_only: true`, and absence of secret keys.
- [x] T7.3: Perform safe local apply/preflight verification of updated staged advisory artifacts and confirm live container/settings.json remain untouched; report exact results and any environment blockers.
- [x] T7.4: Update `.infrakit_tracks/tracks.md` status for `transmission-quickfix-20261228-154155` to `✅ done` only after validation and artifact updates pass.
