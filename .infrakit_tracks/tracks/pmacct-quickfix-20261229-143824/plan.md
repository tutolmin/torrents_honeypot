# Quick-Fix Plan: pmacct

## Requirement

Modify the generated `/usr/local/sbin/pmacct-ssh-scan` utility in `modules/pmacct` so its `nmap` invocation always passes `-Pn` (skip host-discovery probes, since reachability is already confirmed) and `-n` (disable DNS resolution), speeding up manual SSH scans.

## Assumptions

- The change is limited to the `nmap` arguments in `modules/pmacct/templates/pmacct-ssh-scan.sh.tftpl`; the generated script path and all existing flags (`-p22`, `-sV`, `--script ssh-auth-methods`, `--script-args="ssh.user=andrei"`, `--host-timeout`, `--script-timeout`, `-iL`, `-oX`) remain unchanged.
- `-Pn` tells `nmap` to treat all listed targets as up and skip host-discovery probes. Open-port determination and NSE execution remain unchanged, so unavailable hosts still lack an open port-22 + `ssh-auth-methods` result and continue to be classified as unavailable by `pmacct-ssh-scan-parse`.
- `-n` disables reverse-DNS resolution only; numeric IPs remain in `/tmp/ips_22.xml`, preserving parser behavior and non-IP logging.
- The script's built-in `--help` text and module documentation (`README.md`, `.infrakit_context.md`) will be updated to reflect the new `nmap` invocation, and a quick-fix changelog entry will be appended.
- No Terraform variables, outputs, resources, schema, cron, provider constraints, or host-apply logic change.

## Infrastructure Context

| Property | Value |
|----------|-------|
| **Track** | `pmacct-quickfix-20261229-143824` |
| **Cloud Provider** | On-prem / bare metal (single Docker host) |
| **Module Directory** | `modules/pmacct/` |
| **New or Update** | amend existing |

## Input Variables Design

No variable changes.

| Variable | Type | Required | Default | Description | Validation |
|----------|------|----------|---------|-------------|------------|
| _(none)_ | — | — | — | Existing variables unchanged | — |

## Resources to Provision

No new or changed Terraform resource types or arguments. Provider schema verification: N/A — this is a template-only argument change to the existing `local_file.ssh_scan_script` resource; no provider fields are added or modified.

| # | Resource Type | Name | Key Arguments (verified) | Purpose |
|---|---------------|------|--------------------------|---------|
| — | none | — | — | No Terraform resource changes; rendered content hash changes and re-applies the script |

### Modified Files

| File | Change |
|------|--------|
| `modules/pmacct/templates/pmacct-ssh-scan.sh.tftpl` | Add `-Pn` and `-n` to the `nmap` invocation in `run_scan`; update the `--help` behavior text to mention host-discovery and DNS resolution are skipped |
| `modules/pmacct/README.md` | Update SSH scan command examples and behavior descriptions to include `-Pn -n` |
| `modules/pmacct/.infrakit_context.md` | Update manual SSH scan `nmap` invocation and behavior summary |
| `modules/pmacct/.infrakit_changelog.md` | Append quick-fix entry for track `pmacct-quickfix-20261229-143824` |

## Output Values Design

No output changes.

| Output | Source | Description |
|--------|--------|-------------|
| _(none)_ | — | Existing outputs unchanged |

## Tagging & Security

- No resources, metadata headers, or tags change.
- `-n` prevents reverse-DNS lookups and outbound DNS queries; `-Pn` relies on the existing port-22 candidate set derived from observed Transmission peers and previously scanned open-port rows.
- Existing root-only invocation, lock handling, symlink checks, `0600` `/tmp` files, timeouts, and non-IP/non-XML logging remain untouched.

## Validation Plan

- Render `modules/pmacct/templates/pmacct-ssh-scan.sh.tftpl` with representative values and run `bash -n` on the rendered script.
- Confirm the rendered `nmap` command includes `-Pn -n` and retains all existing scan/timeout/input/output arguments; verify `--help` output is accurate.
- Run `tofu -chdir=modules/pmacct fmt -check -recursive` and `terraform -chdir=modules/pmacct validate` (using the existing offline provider mirror if required), confirming `.terraform.lock.hcl` and state files are not modified.
- Run `git diff --check` and verify no unintended files are touched.
- Mark the track done only after validation passes; do not apply to the live host or commit unless separately requested.
