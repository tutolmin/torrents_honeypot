# Implementation Tasks: pmacct quick fix

**Track**: `pmacct-quickfix-20261223-231824`
**Generated**: 2026-12-23
**Source Plan**: `.infrakit_tracks/tracks/pmacct-quickfix-20261223-231824/plan.md`

## Phase 1: Configuration template
- [x] T1.1: Add `sql_optimize_clauses: true` with an explanatory comment to `modules/pmacct/templates/pmacctd.conf.tftpl`

## Phase 2: Host apply verification
- [x] T2.1: Require `sql_optimize_clauses: true` in `verify_apply` in `modules/pmacct/templates/host-apply.sh.tftpl`

## Phase 3: Documentation and artifacts
- [x] T3.1: Update `modules/pmacct/README.md` with the `sql_optimize_clauses` requirement and error context
- [x] T3.2: Update `modules/pmacct/.infrakit_context.md` with the same design detail
- [x] T3.3: Append the `pmacct-quickfix-20261223-231824` entry to `modules/pmacct/.infrakit_changelog.md`

## Phase 4: Validation
- [x] T4.1: Run `terraform fmt -check -recursive` and isolated `terraform init -backend=false` / `terraform validate`
- [x] T4.2: Render templates, run `bash -n` on rendered scripts, and run temp SQLite + `pmacctd` synthetic SYN test confirming rows are inserted without `vlan_in` errors
- [x] T4.3: Re-apply updated config to the live host, verify `pmacctd` active/enabled, journal free of `vlan_in` errors, and `acct` row ingestion works via maintenance script
- [x] T4.4: Mark all tasks complete, update track status to `✅ done`, and report validation results
