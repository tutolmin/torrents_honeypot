# Quick-Fix Plan: transmission

## Requirement

The scripts/utilities developed in `modules/transmission` must support opt-in debug logging via `-v`/`--verbose` and show usage, accepted launch parameters, and examples via `-h`/`--help`.

## Assumptions

- User-facing executable scripts in scope are the two generated Bash utilities:
  - `/usr/local/sbin/torrent-net-apply` (`templates/net-apply.sh.tftpl`, invoked without arguments by `torrent-net-apply.service`)
  - `/var/lib/torrent-opt/rendered/torrent-host-apply.sh` (`templates/host-apply.sh.tftpl`, manual/Terraform orchestrator with `preflight|apply|rollback|destroy` commands)
- Internal snapshot helper files `meta.sh` and `revert-runtime.sh` created inside host-apply snapshots are private rollback artifacts, not standalone user-facing CLIs; they remain unchanged. Advisory files (`nftables`, sysctl, Compose YAML, settings JSON) are configuration artifacts, not scripts.
- `torrent-net-apply` accepts no positional arguments; supports `-v|--verbose` and `-h|--help`; help exits `0` before root/interface checks; unknown arguments/options print usage to stderr and exit `2`; default (no-arg) output remains concise and existing error text/exit codes remain compatible.
- `torrent-host-apply.sh` keeps exactly one of `preflight|apply|rollback|destroy`, supports `-v|--verbose` before/after the command and `-h|--help` (side-effect-free, before root check); unknown/missing/extra arguments print error and usage to stderr and exit `2`.
- Verbose diagnostics go only to stderr, only when `-v`/`--verbose` is supplied, and cover stage/path/configuration/count information without credentials, secrets, or daemon settings file contents. Existing concise stdout summaries remain unchanged.
- Systemd `torrent-net-apply.service` continues to invoke the script without `-v`, preserving concise default behavior. Manual verbose runs can reach the journal via `2>&1 | /usr/bin/logger -t <tag>`.
- No Terraform variables, outputs, resources, provider constraints, or schema change. Only content of existing template-rendered `local_file` scripts changes; existing content-hash triggers already schedule preflight/apply.
- Existing uncommitted workspace changes and live host state are preserved.

## Infrastructure Context

| Property | Value |
|----------|-------|
| **Track** | `transmission-quickfix-20261226-173451` |
| **Cloud Provider** | On-prem / bare metal (single Docker host) |
| **Module Directory** | `modules/transmission/` |
| **New or Update** | amend existing |

## Input Variables Design

No variable changes.

| Variable | Type | Required | Default | Description | Validation |
|----------|------|----------|---------|-------------|------------|
| _(none)_ | — | — | — | Existing variables unchanged | — |

## Resources to Provision

No new or changed Terraform resources, resource arguments, or outputs. Provider schema verification: N/A — no resource types/arguments/attributes are added or modified; only template content of existing `local_file` resources changes.

| # | Resource Type | Name | Key Arguments (verified) | Purpose |
|---|---------------|------|--------------------------|---------|
| — | none | — | — | Existing resources unchanged; only rendered script content updated |

### Modified Files

| File | Change |
|------|--------|
| `modules/transmission/templates/net-apply.sh.tftpl` | Add `VERBOSE=false`, `debug()` writing `DEBUG:` to stderr, `usage()`/`-h`/`--help` with purpose, parameters, behavior, examples and journal capture, argument parsing rejecting unknown args with exit `2`, and debug logs for root/interface checks, ethtool ring/features/coalescing, tc qdisc, traffic shaping validation/apply, and verification; preserve existing errors and default output |
| `modules/transmission/templates/host-apply.sh.tftpl` | Add `VERBOSE=false`, `debug()`, `usage()`/`-h`/`--help` for `preflight|apply|rollback|destroy` with parameters/examples/journal capture, top-level argument parsing (optional `-v`/`--verbose` before/after command, unknown/missing/extra exit `2`), and debug logs for validation/preflight, snapshot capture, installs, verification, cleanup, rollback, error handler, and destroy; preserve default stdout summaries |
| `modules/transmission/README.md` | Document CLI options/commands, `-v`/`--verbose`, `-h`/`--help`, allowed arguments, and journal logging examples for both scripts |
| `modules/transmission/.infrakit_context.md` | Record verbose/help behavior for the generated scripts |
| `modules/transmission/.infrakit_changelog.md` | Append quick-fix entry for track `transmission-quickfix-20261226-173451` |

## Output Values Design

No output changes.

| Output | Source | Description |
|--------|--------|-------------|
| _(none)_ | — | Existing outputs unchanged |

## Tagging & Security

- Generated scripts retain the required metadata headers (`managed-by=terraform`, `environment=prod`, `project=torrent-performance-optimization`).
- Verbose diagnostics write to stderr only and exclude secrets, RPC credentials, and daemon settings file content; no new files, listeners, privileges, or network exposure are introduced.
- Help paths are side-effect free and do not require root; existing root checks, ownership/symlink guards, transactional snapshot/rollback behavior, and tc/nftables safety constraints remain in force.
- No secrets, provider/backend blocks, or new Terraform variables/outputs are introduced.

## Validation Plan

- Run `tofu -chdir=modules/transmission fmt -check`, isolated `init -backend=false`, and `validate` (use `terraform` with offline provider mirror if OpenTofu cannot resolve providers offline; report exactly which validator ran and do not mark done if validation cannot pass).
- Render both updated templates and verify `bash -n` syntax, metadata headers, preserved permissions/paths, and installed/staged script content.
- Smoke-test both scripts: `--help`/`-h` exits `0` with options/examples and no side effects; unknown arguments/options and host-apply missing/extra arguments exit `2`; `-v`/`--verbose` emits DEBUG lines only to stderr; default invocations emit no DEBUG and preserve existing concise output/JSON/state formats.
- Use read-only live checks where safe (`torrent-host-apply.sh preflight -v`, service status, script help) and avoid mutating live network configuration solely for smoke tests; use isolated/mocked execution for verbose apply paths where feasible.
- Apply updated module locally with existing live state, verify installed/staged scripts support the new CLI, verify `torrent-net-apply.service` active/enabled, and verify journal capture with `logger`; no reboot.
- Update `.infrakit_tracks/tracks.md` for `transmission-quickfix-20261226-173451` to `✅ done` only after validation and verification pass.
