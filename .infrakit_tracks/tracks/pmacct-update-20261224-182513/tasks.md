# Implementation Tasks: pmacct

**Track**: `pmacct-update-20261224-182513`
**Generated**: 2026-12-24
**Source Plan**: `.infrakit_tracks/tracks/pmacct-update-20261224-182513/plan.md`

## Phase 1: templates/pmacct-ssh-scan.sh.tftpl

- [x] T1.1: Create `modules/pmacct/templates/pmacct-ssh-scan.sh.tftpl` with shebang, metadata header, manual-usage comments, `set -Eeuo pipefail`, PATH, `DB_PATH="${sqlite_db_path}"`, `PARSER_PATH="${ssh_scan_parser_path}"`, and fixed `/tmp` paths
- [x] T1.2: Implement lock protocol for `/tmp/pmacct-ssh-scan.lock`: reject symlink/non-regular lock, active PID exits `3` without changes, invalid/inactive/stale PID removed, atomic no-clobber root-owned `0600` acquisition, EXIT/HUP/INT/TERM cleanup trap
- [x] T1.3: Implement prerequisite checks (root, `sqlite3`, `nmap`, `python3`, core utilities) and DB/table validation (`ports`, `targets`), rejecting symlink/non-regular DB
- [x] T1.4: Implement target extraction `SELECT DISTINCT ip FROM ports WHERE port = 22 ORDER BY ip` into atomic root-owned `0600` `/tmp/ips_22.txt` with IP validation and symlink/non-regular rejection; empty result leaves empty file, skips nmap, exits `0`
- [x] T1.5: Implement symlink/non-regular checks and atomic root-owned `0600` `/tmp/ips_22.xml` preparation; execute exact command `nmap -p22 -sV --script ssh-auth-methods --script-args="ssh.user=andrei" -iL /tmp/ips_22.txt -oX /tmp/ips_22.xml`; abort with no DB changes on nmap failure
- [x] T1.6: Invoke `python3 "$PARSER_PATH" --xml /tmp/ips_22.xml --targets /tmp/ips_22.txt --db "$DB_PATH"`, propagate errors with lock cleanup, log concise counts/status only and never IP lists

## Phase 2: templates/pmacct-ssh-scan-parse.py.tftpl

- [x] T2.1: Create `modules/pmacct/templates/pmacct-ssh-scan-parse.py.tftpl` with shebang, metadata header comments, stdlib-only imports, and argparse `--xml`/`--targets`/`--db`
- [x] T2.2: Validate XML/targets/DB paths (reject symlink/non-regular/unreadable, root-owned perms where applicable) and load/validate target IPs with `ipaddress`; exit `0` counts-only if no targets
- [x] T2.3: Parse XML namespace-safely for host status `up`, port 22 `open` tcp, `service` product+version string, `ssh-auth-methods` script presence and all `<table>`/`<elem>` methods; classify available vs unavailable targets
- [x] T2.4: Implement single SQLite transaction (`busy_timeout=5000`, `BEGIN IMMEDIATE`) clearing `targets WHERE port=22`, deleting all `ports` and `targets` rows for unavailable IPs, upserting only `password`-capable targets into `targets(ip, port, version)` with parameterized SQL; rollback/no changes on parse or SQL error
- [x] T2.5: Print concise counts-only summary (no IPs/XML) and concise errors; preserve `acct`/`peers` and reachable non-password `ports` rows

## Phase 3: templates/pmacct-schema.sql.tftpl

- [x] T3.1: Append idempotent `CREATE TABLE IF NOT EXISTS targets (ip TEXT NOT NULL, port INTEGER NOT NULL, version TEXT NOT NULL, PRIMARY KEY (ip, port));` without altering `acct`/`peers`/`ports`

## Phase 4: templates/host-apply.sh.tftpl

- [x] T4.1: Add `SSH_SCAN_SCRIPT_PATH`, `SSH_SCAN_PARSER_PATH`, `STAGED_SSH_SCAN`, `STAGED_SSH_SCAN_PARSER` constants
- [x] T4.2: Extend `preflight_host` with `require_cmd python3`, staged files existence checks, and `check_final_path` for both new install paths
- [x] T4.3: Extend `snapshot_setup`/`rollback_apply` with snapshot/restore for both new scripts
- [x] T4.4: Extend `apply_host` to `install_atomic` both staged scripts with mode `0755`, preserving schema/service stop/restart behavior
- [x] T4.5: Extend `verify_apply` for module ownership/executability of both scripts, Python syntax check, required tables incl. `targets`, and `targets` columns/PK verification; keep existing cron assertions unchanged
- [x] T4.6: Extend `destroy_host` symlink/regular/ownership checks and removal loop to include both new script paths, preserving SQLite database

## Phase 5: main.tf

- [x] T5.1: Add `ssh_scan_script_path` and `ssh_scan_parser_path` locals and include both in `local.managed_files`
- [x] T5.2: Add `local_file.ssh_scan_script` and `local_file.ssh_scan_parser` staging resources with proper templates and `file_permission = "0755"`
- [x] T5.3: Pass `ssh_scan_script_path` and `ssh_scan_parser_path` to `local_file.host_apply_script` template
- [x] T5.4: Extend `local.apply_triggers` with both paths and rendered content hashes
- [x] T5.5: Add both new `local_file` resources to `null_resource.preflight` and `null_resource.apply` `depends_on` lists

## Phase 6: Documentation and Artifacts

- [x] T6.1: Update `modules/pmacct/README.md` with manual SSH scan utility usage, prerequisites, lock/file/nmap/parse/DB semantics, `targets` table, managed paths, unchanged cron, security notes, validation instructions
- [x] T6.2: Update `modules/pmacct/.infrakit_context.md` files, resources, runtime paths, `targets` data model, scanner behavior, ownership/destroy
- [x] T6.3: Append update entry to `modules/pmacct/.infrakit_changelog.md` with track `pmacct-update-20261224-182513`, added/modified elements, in-place state impact

## Phase 7: Validation and Testing

- [x] T7.1: Run `terraform fmt -check -recursive` from repository root
- [x] T7.2: Run isolated `terraform init -backend=false` and `terraform validate` on a temp copy of `modules/pmacct`
- [x] T7.3: Render templates and check `bash -n` for `pmacct-ssh-scan` and `host-apply.sh`, Python `ast.parse`/compile check for `pmacct-ssh-scan-parse`, and `sh -n` for unchanged cron
- [x] T7.4: Run functional lock tests: active PID exits `3` leaving lock/files untouched; stale/invalid lock removed; lock removed on normal/error exits; symlink/non-regular lock rejected
- [x] T7.5: Run functional extraction/file tests with controlled `/tmp` fixtures and temp DB: unique sorted port-22 IPs to `/tmp/ips_22.txt` root `0600`; no rows → empty file, skip nmap, exit `0`; symlink/non-regular `/tmp/ips_22.txt` and `/tmp/ips_22.xml` rejected; exact nmap command verified; nmap failure leaves DB unchanged
- [x] T7.6: Run functional XML/parser/SQLite tests: password-capable host upserted with product+version; publickey-only host absent from `targets` but retained in `ports`; down/closed-port/missing-script hosts deleted from `ports` and `targets`; stale port-22 targets cleared; pre-existing `acct`/`peers`/unrelated rows preserved; malformed XML rolls back; no IP lists in logs
- [x] T7.7: Apply live module update with existing config (`-var 'pmacctd_config_path=/etc/pmacct/pmacctd-peer.conf'`) and verify both scripts installed root-owned executable, cron unchanged/no SSH entry, `targets` columns/PK valid, existing data preserved, `pmacctd.service` active/enabled

## Phase 8: Track Registry

- [x] T8.1: Update `.infrakit_tracks/tracks.md` status for `pmacct-update-20261224-182513` to `✅ done` after all validation and live verification pass
