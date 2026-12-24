# Quick-Fix Plan: pmacct

## Requirement
The manual SSH scan (`/usr/local/sbin/pmacct-ssh-scan`, invoked by the user as `/usr/local/bin/pmacct-ssh-scan`) hangs on an unresponsive host during `nmap` NSE `ssh-auth-methods` / version probing. Add `nmap`-native timeouts so an unresponsive host cannot block the scan indefinitely; timed-out hosts are skipped and processed as unavailable by the existing parser without modifying impossible/unrelated data.

## Assumptions
- The installed utility path is `/usr/local/sbin/pmacct-ssh-scan` (the user's `/usr/local/bin/...` is treated as a path typo), with parser `/usr/local/sbin/pmacct-ssh-scan-parse`.
- Fixed timeout constants in the Bash template (no new Terraform variables/outputs/resources):
  - per-host timeout: `--host-timeout 120s`;
  - NSE per-script timeout: `--script-timeout 60s`.
- No external/overall timeout wrapper is added; `nmap`-native limits are sufficient per user decision.
- All existing scanner flags remain intact. Updated command:
  ```bash
  nmap -p22 -sV --script ssh-auth-methods --script-args="ssh.user=andrei" --host-timeout 120s --script-timeout 60s -iL /tmp/ips_22.txt -oX /tmp/ips_22.xml
  ```
- A host that hits either nmap timeout is skipped/times out at the NSE layer. It lacks the required `up` + open-port-22 + `ssh-auth-methods` result, so the existing Python parser classifies it as unavailable, deletes all its rows from `ports`/`targets`, and does not insert it into `targets`. If `nmap` exits non-zero, the existing script aborts with `ssh-scan: ERROR: nmap SSH scan failed.` before parsing, leaves SQLite unchanged, preserves root-owned `0600` `/tmp/ips_22.xml`, and removes the lock via the existing cleanup trap.
- The currently hung process (PID 2932385 and its `nmap` child) will be terminated after plan approval before live apply verification; partial XML/lock cleanup will be handled safely.
- Nmap 7.95 on the host supports `--host-timeout` and `--script-timeout` (confirmed via man page/help).

## Infrastructure Context

| Property | Value |
|----------|-------|
| **Track** | `pmacct-quickfix-20261224-204817` |
| **Cloud Provider** | On-prem / bare metal (single host) |
| **Module Directory** | `modules/pmacct/` |
| **New or Update** | amend existing |
| **Change Class** | quick fix, additive/behavioural hardening |

## Input Variables Design

No new variables; existing variables unchanged:

| Variable | Type | Required | Default | Description | Validation |
|----------|------|----------|---------|-------------|------------|
| _(none)_ | — | — | — | Fixed timeout constants live in the rendered scanner script | — |

## Resources to Provision

No new Terraform resources or provider arguments. Existing `hashicorp/local` `local_file` and `hashicorp/null` `null_resource` usage is unchanged. Provider schema verification: N/A — no new resource types or arguments are introduced.

| # | Resource Type | Name | Key Arguments (verified) | Purpose |
|---|---------------|------|--------------------------|---------|
| — | none | — | — | Only existing template content changes |

### Modified Files

| File | Change |
|------|--------|
| `modules/pmacct/templates/pmacct-ssh-scan.sh.tftpl` | Add timeout constants and `--host-timeout` / `--script-timeout` flags to the nmap invocation |
| `modules/pmacct/README.md` | Document per-host/per-script nmap timeout behavior, updated invocation, and timeout failure semantics |
| `modules/pmacct/.infrakit_context.md` | Document timeout constants, nmap flags, and unavailable handling |
| `modules/pmacct/.infrakit_changelog.md` | Append quick-fix entry for `pmacct-quickfix-20261224-204817` |

`host-apply.sh.tftpl`, `main.tf`, variables, outputs, schema, and cron remain unchanged (no new prerequisite or wrapper command).

## Output Values Design

No new or changed outputs.

| Output | Source | Description |
|--------|--------|-------------|
| _(unchanged)_ | existing outputs | `managed_files` and all existing outputs remain compatible |

## Tagging & Security

- `local_file`/`null_resource` have no native tags; generated host artifacts retain the required metadata headers (`environment=prod`, `managed-by=terraform`, `project=torrent-performance-optimization`).
- No hardcoded secrets, no new listeners, no cron changes, no provider/backend changes.
- Timeout failure semantics preserve existing safety: non-zero nmap abort leaves SQLite untouched; timed-out hosts are handled by the existing single SQLite transaction as unavailable; existing `/tmp` symlink/non-regular/ownership/mode protections and lock cleanup are preserved.

## Validation Plan

- `terraform fmt -check -recursive`; isolated `terraform init -backend=false` and `terraform validate`.
- Render templates; `bash -n` on `pmacct-ssh-scan` and `host-apply.sh`; Python `ast.parse` on parser; `sh -n` on unchanged cron.
- Update functional tests:
  - stub `nmap` verifies exact updated flags including `--host-timeout 120s --script-timeout 60s`;
  - add XML fixture coverage where timed-out host has no `ssh-auth-methods` result/port-22 result and is removed from `ports`/`targets`;
  - all existing lock/extraction/symlink/XML/SQLite preservation tests still pass.
- Terminate the currently hung scan, apply live module update with `-var 'pmacctd_config_path=/etc/pmacct/pmacctd-peer.conf'`, verify installed script contains timeout flags, both scripts installed root-owned executable, cron unchanged/no SSH entry, `targets` schema/data preserved, `pmacctd.service` active/enabled.
