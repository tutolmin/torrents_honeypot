# Implementation Tasks: pmacct

**Track**: `pmacct-quickfix-20261229-143824`
**Generated**: 2026-12-29
**Source Plan**: `.infrakit_tracks/tracks/pmacct-quickfix-20261229-143824/plan.md`

## Phase 1: Script template

- [x] T1.1: Update `modules/pmacct/templates/pmacct-ssh-scan.sh.tftpl` — add `-Pn` and `-n` to the `nmap` invocation in `run_scan`, preserving all existing port, service/script, timeout, input-list, and XML-output arguments.
- [x] T1.2: Update the template `usage` behavior text to document that `nmap` skips host-discovery probes (`-Pn`) and DNS resolution (`-n`).

## Phase 2: Documentation and artifacts

- [x] T2.1: Update `modules/pmacct/README.md` SSH scan workflow/command examples and behavior description to include `nmap -Pn -n`.
- [x] T2.2: Update `modules/pmacct/.infrakit_context.md` manual SSH scan invocation and behavior summary to include `-Pn -n`.
- [x] T2.3: Append a quick-fix entry to `modules/pmacct/.infrakit_changelog.md` for track `pmacct-quickfix-20261229-143824`.

## Phase 3: Validation and completion

- [x] T3.1: Render the SSH scan template with representative values, run `bash -n`, verify the `nmap` line includes `-Pn -n` with all prior arguments, and check `--help` text.
- [x] T3.2: Run `tofu -chdir=modules/pmacct fmt -check -recursive`, isolated validation (`terraform validate` with the offline mirror if needed), and `git diff --check`; confirm `.terraform.lock.hcl`, state files, and unrelated changes are untouched.
- [x] T3.3: Update `.infrakit_tracks/tracks.md` status for `pmacct-quickfix-20261229-143824` to `✅ done` only after validation passes.
