# Implementation Tasks: transmission

**Track**: `transmission-quickfix-20261226-155727`
**Generated**: 2026-12-26
**Source Plan**: `.infrakit_tracks/tracks/transmission-quickfix-20261226-155727/plan.md`

## Phase 1: Unit template

- [x] T1.1: Update `modules/transmission/templates/net-apply.service.tftpl` to add `Wants=network-online.target` and include `network-online.target` in `After=` while preserving metadata, `network-pre.target`, device ordering/BindsTo, `ExecStart`, and `WantedBy=`

## Phase 2: Documentation and artifacts

- [x] T2.1: Update `modules/transmission/README.md` to document the `network-online.target` boot-ordering dependency for `torrent-net-apply.service`
- [x] T2.2: Update `modules/transmission/.infrakit_context.md` with the unit dependency
- [x] T2.3: Append quick-fix entry to `modules/transmission/.infrakit_changelog.md` for track `transmission-quickfix-20261226-155727`

## Phase 3: Validation and live verification

- [x] T3.1: Run `tofu -chdir=modules/transmission fmt -check`, isolated `init -backend=false`, and `validate` (use `terraform` if needed)
- [x] T3.2: Render `torrent-net-apply.service` for `enp4s0`, verify exact `Wants=`/`After=`/`BindsTo=`/`WantedBy=` lines and metadata, and run `systemd-analyze verify` on a staged copy where feasible
- [x] T3.3: Apply the updated module live for `enp4s0`, verify installed unit content and systemd `After`/`Wants` properties include `network-online.target`, verify `torrent-net-apply.service` restarts successfully and is active
- [x] T3.4: Update `.infrakit_tracks/tracks.md` status for `transmission-quickfix-20261226-155727` to `✅ done` only after validation passes
