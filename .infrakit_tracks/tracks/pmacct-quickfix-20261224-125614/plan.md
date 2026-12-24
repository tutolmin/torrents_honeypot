# Quick-Fix Plan: pmacct

## Requirement

Modernize the maintenance script (installed as `/usr/local/sbin/pmacct-peer-maintenance`, template `modules/pmacct/templates/pmacct-peer-maintenance.sh.tftpl`) so it can not only count unique peer IP addresses for a rolling time window but also export those IP addresses to a plain text file containing one IP address per line.

## Assumptions

- Keep existing `maintain` and `count --window <1h|1d|1w|N> [--json]` behavior unchanged.
- Add subcommand: `export --window <1h|1d|1w|N> --output <path>`.
- Export uses the same rolling-window semantics as `count`: rows in `peers` with `last_seen >= now - window`.
- Output is plain text with one IP per line, sorted deterministically by IP, deduplicated (table primary key), and newline-terminated when non-empty. An empty result writes an empty file.
- Write atomically in the destination directory via a temporary file (`0600`) followed by `mv`, cleaning up the temporary file on failure so an existing target remains intact.
- Validate `--output`: non-empty, not a directory or symlink, not the SQLite database path (including resolved path), parent directory exists and is writable/executable.
- No Terraform input/output or provider schema changes; existing verified `hashicorp/local` and `hashicorp/null` resources are unchanged.

## Infrastructure Context

| Property | Value |
|----------|-------|
| **Track** | `pmacct-quickfix-20261224-125614` |
| **Cloud Provider** | On-prem / bare metal (single Docker host) |
| **Module Directory** | `modules/pmacct/` |
| **New or Update** | Amend existing module |

## Input Variables Design

No changes.

| Variable | Type | Required | Default | Description | Validation |
|----------|------|----------|---------|-------------|------------|
| existing 6 variables | unchanged | unchanged | unchanged | unchanged | unchanged |

## Resources to Provision

No new Terraform resources. Existing `local_file.maintenance_script` content hash changes and triggers re-apply/install of the updated script.

| # | Resource Type | Name | Key Arguments (verified) | Purpose |
|---|---------------|------|--------------------------|---------|
| 1 | `local_file` | `maintenance_script` | updated template content, `file_permission = "0755"` | Render updated maintenance script with `export` subcommand |
| 2 | `null_resource` | `apply` | trigger changes on rendered maintenance script hash | Install updated script on host and verify |

## Output Values Design

No changes.

| Output | Source | Description |
|--------|--------|-------------|
| `maintenance_script_path` | `local.maintenance_script_path` | Same installed script path; now supports `export` |

## Tagging & Security

- Existing metadata headers and ownership checks remain unchanged.
- Exported file contains IP addresses: written with restrictive mode `0600`, rejects directory/symlink targets and the SQLite DB path, and never logs the IP list in normal output.
- Errors return non-zero with clear stderr messages; temporary file cleanup on failure preserves any existing output file.
- No secrets, new network exposure, or provider/backend changes.

## Planned Changes

1. Update `modules/pmacct/templates/pmacct-peer-maintenance.sh.tftpl`:
   - document `export --window <1h|1d|1w|N> --output <path>` in usage;
   - parse `--window`, `--window=`, `--output`, `--output=`;
   - reuse `parse_window_hours` and SQLite query helpers;
   - validate output path and reject directory/symlink/DB path collisions;
   - write `SELECT ip FROM peers WHERE last_seen >= <cutoff> ORDER BY ip;` to a temp file in the destination directory, `chmod 0600`, atomic `mv`, cleanup temp on failure;
   - print concise summary (`window_hours`, `exported_ips`, `output`) without dumping IPs;
   - preserve `maintain` and `count` behavior, exit codes, and logging.
2. Update `modules/pmacct/README.md` and `modules/pmacct/.infrakit_context.md` with `export` usage, output format, permissions, and failure behavior.
3. Append `quick_fix` entry to `modules/pmacct/.infrakit_changelog.md`.
4. Validate with `terraform fmt -check -recursive`, isolated `terraform init -backend=false`/`validate`, rendered `bash -n`, temp SQLite functional tests (window semantics, sorted one-per-line unique output, empty result, invalid args/path errors, locked DB failure preserving existing target, `0600` mode), then live re-apply and export verification.
