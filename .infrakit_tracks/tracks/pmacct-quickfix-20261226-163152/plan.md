# Quick-Fix Plan: pmacct

## Requirement

Generated pmacct scripts have sparse logging. Add support for `-v`/`--verbose` so operators can see more diagnostic information in the system journal, and add `--help` to describe each script's behavior with examples and accepted launch parameters.

## Assumptions

- Scope covers all generated executable scripts in `modules/pmacct/templates/`: `pmacct-peer-maintenance`, `pmacct-port-scan`, `pmacct-ssh-scan`, `pmacct-ssh-scan-parse`, and `host-apply.sh`.
- Every script accepts `-h`/`--help`; help exits `0` without requiring root, touching files/DB, acquiring locks, or running scans/apply actions, and documents purpose, options, allowed arguments/subcommands, constraints, and examples.
- Every script accepts `-v`/`--verbose`; verbose diagnostics go to stderr so normal stdout results remain machine-readable (notably `pmacct-peer-maintenance count --json`). Default behavior and concise default output remain unchanged when `-v` is not supplied.
- Existing cron commands continue to pipe stdout/stderr through `/usr/bin/logger -t pmacct-peer-maintenance`, so verbose output on stderr reaches the system journal whenever a script is invoked with `-v` (explicit examples will be documented, including manual `2>&1 | logger` usage). Cron defaults remain non-verbose; no new Terraform variable is added unless requested.
- Verbose logs include operational context and counts/stages (paths, lock acquisition/release, scan/parser stages, row/port/target counts, SQLite transaction outcomes) but never IP lists, XML contents, or credentials.
- `pmacct-ssh-scan-parse` gets `-v`/`--verbose` and an enhanced argparse description/epilog with examples; `--help` is provided by argparse.
- Unknown options or invalid argument combinations print usage to stderr and exit `2`; script-specific errors keep existing non-zero behavior. Existing `pmacct-peer-maintenance` commands/flags remain compatible.
- No Terraform variables, outputs, resources, provider constraints, or module interfaces change. No provider schema lookup is needed because no resource arguments or attributes are added or changed; only template content of existing `local_file` resources changes, and existing content-hash triggers pick up the updates.
- Existing working-tree changes and live host configuration remain untouched aside from deploying the updated generated scripts during verification.

## Infrastructure Context

| Property | Value |
|----------|-------|
| **Track** | `pmacct-quickfix-20261226-163152` |
| **Cloud Provider** | On-prem / bare metal (single Docker host) |
| **Module Directory** | `modules/pmacct/` |
| **New or Update** | amend existing |

## Input Variables Design

No variable changes.

| Variable | Type | Required | Default | Description | Validation |
|----------|------|----------|---------|-------------|------------|
| _(none)_ | — | — | — | Existing 7 variables unchanged | — |

## Resources to Provision

No new or changed Terraform resources, arguments, or outputs. The rendered content of existing staged `local_file` scripts changes through their templates; existing `null_resource` triggers already include rendered content hashes. Provider schema verification: N/A (no resource/schema changes).

| # | Resource Type | Name | Key Arguments (verified) | Purpose |
|---|---------------|------|--------------------------|---------|
| — | none | — | — | Existing resources unchanged; only template content updated |

### Modified Files

| File | Change |
|------|--------|
| `modules/pmacct/templates/pmacct-peer-maintenance.sh.tftpl` | Add global/subcommand `-v`/`--verbose` parsing, stderr debug logging, and expanded `--help`/`-h` usage with commands, valid ranges, and examples; preserve existing maintain/count/export behavior and JSON output |
| `modules/pmacct/templates/pmacct-port-scan.sh.tftpl` | Add `-v`/`--verbose` and `-h`/`--help` argument parsing, stderr debug logging at lock/rotation/scan/SQLite stages, unknown-arg errors, and detailed help/examples |
| `modules/pmacct/templates/pmacct-ssh-scan.sh.tftpl` | Add `-v`/`--verbose` and `-h`/`--help` argument parsing, stderr debug logging at lock/extract/scan/parser stages, unknown-arg errors, and detailed help/examples |
| `modules/pmacct/templates/pmacct-ssh-scan-parse.py.tftpl` | Add `-v`/`--verbose` and detailed argparse help/epilog examples; emit stderr debug diagnostics for target/XML parse/SQLite transaction stages without changing default summary output |
| `modules/pmacct/templates/host-apply.sh.tftpl` | Add `-v`/`--verbose` and `-h`/`--help` handling around `{preflight|apply|destroy}`, stderr debug logging for validation/snapshot/install/verify/rollback/destroy stages, and expanded help/examples |
| `modules/pmacct/README.md` | Document `-v`/`--verbose` and `--help` usage, journal capture examples, and per-script CLI behavior |
| `modules/pmacct/.infrakit_context.md` | Record verbose/help capabilities on templates |
| `modules/pmacct/.infrakit_changelog.md` | Append quick-fix entry for `pmacct-quickfix-20261226-163152` |

## Output Values Design

No output changes.

| Output | Source | Description |
|--------|--------|-------------|
| _(none)_ | — | Existing 9 outputs unchanged |

## Tagging & Security

- All generated scripts retain the required metadata headers (`managed-by=terraform`, `environment=prod`, `project=torrent-performance-optimization`).
- Verbose diagnostics write to stderr only and exclude IP lists, XML content, credentials, and secrets; no new files, listeners, or privileges are introduced.
- Help paths are side-effect free and safe to run as a non-root operator; existing root checks, file ownership checks, symlink protections, lock protocols, and transactional behavior remain in force.
- No secrets, provider changes, backend/provider blocks, or new module variables are introduced; existing file permissions and security defaults are preserved.

## Validation Plan

- Run `tofu -chdir=modules/pmacct fmt -check`, isolated `init -backend=false`, and `validate` (use offline provider mirror or `terraform` if needed; report any validator limitation and do not mark done if validation cannot pass).
- Render all five updated templates and run `bash -n` for the four shell scripts, Python syntax/AST check for the parser, and verify metadata headers and staged paths.
- Smoke-test CLI behavior on rendered/staged copies: `--help`/`-h` exits `0` and prints purpose/options/examples; unknown args exit `2`; `-v`/`--verbose` emits diagnostics on stderr while default invocation remains concise and existing `count --json` remains valid JSON; ensure tests do not mutate live data where avoidable.
- Apply the updated module live with existing host settings, verify installed scripts contain the new CLI support, run installed `--help` checks, and verify verbose read-only/diagnostic invocations as feasible; confirm `pmacctd.service` remains active/enabled and do not reboot the host.
- Update `.infrakit_tracks/tracks.md` to `✅ done` only after validation and verification pass.
