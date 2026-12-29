# Quick-Fix Plan: transmission

## Requirement

`torrent-net-apply.service` starts at boot as soon as `sys-subsystem-net-devices-enp4s0.device` appears, before NetworkManager has brought `enp4s0` administratively up, so `/usr/local/sbin/torrent-net-apply` exits with `network interface enp4s0 is not administratively up.` Add the appropriate systemd dependency/ordering to the unit so it waits until the network is online before applying tuning.

## Assumptions

- The host is Debian with NetworkManager managing `enp4s0`; `network-online.target` is reached after `NetworkManager-wait-online.service` completes, which in the failing boot happened at 15:30:56 after `enp4s0` activation, while `torrent-net-apply.service` started at 15:30:52.
- Add `Wants=network-online.target` and `network-online.target` to `After=` in the existing unit. Keep the existing `network-pre.target` ordering, `sys-subsystem-net-devices-<interface>.device` ordering/BindsTo, and `WantedBy=multi-user.target sys-subsystem-net-devices-<interface>.device` install directives.
- This is a unit-ordering fix only; no retry loop or script changes are needed for the reported boot-time race.
- Existing working-tree changes setting the default interface to `enp4s0` are preserved; live verification targets `enp4s0`.
- No Terraform variables, outputs, resources, provider arguments, secrets, cron entries, or unrelated host configuration are changed.

## Infrastructure Context

| Property | Value |
|----------|-------|
| **Track** | `transmission-quickfix-20261226-155727` |
| **Cloud Provider** | On-prem / bare metal (single Docker host) |
| **Module Directory** | `modules/transmission/` |
| **New or Update** | amend existing |

## Input Variables Design

No input variable changes; existing `interface` remains the interface used to render the device and ordering directives.

| Variable | Type | Required | Default | Description | Validation |
|----------|------|----------|---------|-------------|------------|
| _(none)_ | — | — | — | Existing variables unchanged | — |

## Resources to Provision

No new Terraform resources, provider arguments, or provider schema changes. The change updates only the rendered content of the existing `local_file.net_tune_service` template. Existing `local_file`/`null_resource` usage and provider constraints (`hashicorp/local ~> 2.5`, `hashicorp/null ~> 3.2`) are unchanged, so provider schema verification is N/A. The existing `net_service_rendered` trigger already hashes rendered unit content, so a normal apply picks up the change.

| # | Resource Type | Name | Key Arguments (verified) | Purpose |
|---|---------------|------|--------------------------|---------|
| — | none | — | — | No resource or argument changes; only `templates/net-apply.service.tftpl` content changes |

### Modified Files

| File | Change |
|------|--------|
| `modules/transmission/templates/net-apply.service.tftpl` | Add `Wants=network-online.target` and include `network-online.target` in `After=` |
| `modules/transmission/README.md` | Document the network-online boot ordering dependency |
| `modules/transmission/.infrakit_context.md` | Record the unit dependency |
| `modules/transmission/.infrakit_changelog.md` | Append quick-fix entry for `transmission-quickfix-20261226-155727` |

## Output Values Design

No output changes.

| Output | Source | Description |
|--------|--------|-------------|
| _(none)_ | — | Existing outputs unchanged |

## Tagging & Security

- Generated unit keeps the required metadata header (`managed-by=terraform`, `environment=prod`, `project=torrent-performance-optimization`).
- No secrets, credentials, network listeners, provider changes, or new privileged behavior.
- Existing transaction/rollback/ownership/cleanup protections and host-apply behavior remain intact.

## Validation Plan

- Run formatting and validation: `tofu -chdir=modules/transmission fmt -check`, isolated `init -backend=false`, and `validate` (use `terraform` if needed).
- Render `torrent-net-apply.service` for `enp4s0`, confirm metadata and exact `Wants=`/`After=` lines, preserve existing `BindsTo=` and `WantedBy=` lines, and run `systemd-analyze verify` on a staged copy where feasible.
- Apply the updated module live with interface `enp4s0`, verify installed `/etc/systemd/system/torrent-net-apply.service` contains the dependency, verify `systemctl show` reports `network-online.target` in `After` and `Wants`, and confirm `systemctl restart torrent-net-apply.service` succeeds and the service is active.
- Do not reboot the host during validation; confirm the boot ordering through unit directives and systemd dependency graph.
