# Implementation Tasks: pmacct

**Track**: `pmacct-update-20261224-153513`
**Generated**: 2026-12-24
**Source Plan**: `.infrakit_tracks/tracks/pmacct-update-20261224-153513/plan.md`

## Phase 1: variables.tf

- [x] T1.1: Declare variable `scan_ports` (type: `string`, required: no, default: `"22"`, description: nmap `-p` port specification; no validation block)

## Phase 2: templates/pmacct-port-scan.sh.tftpl

- [x] T2.1: Create `modules/pmacct/templates/pmacct-port-scan.sh.tftpl` with metadata header, `set -Eeuo pipefail`, PATH, `DB_PATH="${sqlite_db_path}"`, `SCAN_PORTS="${scan_ports}"`, and nmap syntax examples in comments (`22`, `22,80,443`, `8000-8100`, `22,80-82,443`)
- [x] T2.2: Implement lock protocol for `/tmp/pmacct-port-scan.lock`: reject symlink/non-regular lock, active PID exits `3` without changes, invalid/inactive/stale PID removed, atomic no-clobber root-owned `0600` acquisition, and EXIT/INT/TERM cleanup trap
- [x] T2.3: Implement `/tmp` path validation rejecting symlinks/non-regular files for `/tmp/ips.txt`, `/tmp/ips_pending.txt`, `/tmp/ips_checked.txt`, `/tmp/nmap.out`, and atomic root-owned `0600` rotations/output writes
- [x] T2.4: Implement rotation semantics: pending→checked overwrite (missing pending creates empty checked), missing ips exits non-zero after lock release without scanning, ips→pending overwrite, and empty/no-remaining-IP pending skips nmap with exit `0`
- [x] T2.5: Implement runtime prerequisite checks and exact scan command `sudo nmap -Pn -p "$SCAN_PORTS" -d -n -iL /tmp/ips_pending.txt --excludefile /tmp/ips_checked.txt -T4 -oG /tmp/nmap.out`, ensuring `/tmp/nmap.out` is root-owned `0600` and never a symlink
- [x] T2.6: Implement grepable-output parser for `Host: <IP> ()  Ports: ...` extracting every `<PORT>/open/tcp/...` entry, ignoring closed/filtered/non-open entries and validating IP/port pairs
- [x] T2.7: Implement SQLite persistence using one `sqlite3 -bail -cmd ".timeout 5000"` transaction (`BEGIN IMMEDIATE`/`COMMIT`) with `INSERT INTO ports(ip, port, checked_at) VALUES (...) ON CONFLICT(ip, port) DO UPDATE SET checked_at = excluded.checked_at;` using single Unix timestamp
- [x] T2.8: Implement concise status/error logging only (`scanned_hosts`/`open_ports`/`upserted` summary or errors), never emitting IP lists; exit `0` on valid scan/parse/persistence even with no open ports

## Phase 3: templates/pmacct-schema.sql.tftpl

- [x] T3.1: Append idempotent `CREATE TABLE IF NOT EXISTS ports (ip TEXT NOT NULL, port INTEGER NOT NULL, checked_at INTEGER NOT NULL, PRIMARY KEY (ip, port));` to `modules/pmacct/templates/pmacct-schema.sql.tftpl` without altering `acct`/`peers` definitions

## Phase 4: templates/pmacct-peer-maintenance.cron.tftpl

- [x] T4.1: Add `${port_scan_script_path}` variable usage and append scanner invocation after `maintain` and `export` on the same cron line, piping output/errors through `/usr/bin/logger -t pmacct-peer-maintenance` while preserving `${cleanup_schedule}`

## Phase 5: templates/host-apply.sh.tftpl

- [x] T5.1: Add `PORT_SCAN_SCRIPT_PATH="${port_scan_script_path}"` and `STAGED_PORT_SCAN="$STAGING_DIR/pmacct-port-scan"` constants to `host-apply.sh.tftpl`
- [x] T5.2: Extend `preflight_host` with `require_cmd nmap`, `require_cmd sudo`, staged scanner existence check, and `check_final_path "$PORT_SCAN_SCRIPT_PATH" "port scan script"`
- [x] T5.3: Extend snapshot/rollback with `snapshot_file port_scan "$PORT_SCAN_SCRIPT_PATH"` and `restore_snapshot_file port_scan "$PORT_SCAN_SCRIPT_PATH"`
- [x] T5.4: Extend `apply_host` to `install_atomic "$STAGED_PORT_SCAN" "$PORT_SCAN_SCRIPT_PATH" 0755` and keep schema application creating `ports` idempotently
- [x] T5.5: Extend `verify_apply` to require module ownership and executability of `$PORT_SCAN_SCRIPT_PATH`, require scanner command in cron with logger, require `acct`/`peers`/`ports` tables, and verify `ports` columns (`ip`, `port`, `checked_at`) and composite primary key order (`ip`, `port`)
- [x] T5.6: Extend `destroy_host` symlink/regular/ownership checks and removal loop to include `$PORT_SCAN_SCRIPT_PATH`, preserving SQLite database

## Phase 6: main.tf

- [x] T6.1: Add `port_scan_script_path = "/usr/local/sbin/pmacct-port-scan"` local and include it in `local.managed_files`
- [x] T6.2: Add `resource "local_file" "port_scan_script"` staging `/var/lib/pmacct/rendered/pmacct-port-scan` from `templates/pmacct-port-scan.sh.tftpl` with `metadata_header`, `sqlite_db_path`, `scan_ports`, and `file_permission = "0755"`
- [x] T6.3: Pass `port_scan_script_path` to `local_file.maintenance_cron` template and `port_scan_script_path` to `local_file.host_apply_script` template
- [x] T6.4: Extend `local.apply_triggers` with `scan_ports`, `port_scan_script_path`, and `port_scan_script_rendered = local_file.port_scan_script.content_sha256`
- [x] T6.5: Add `local_file.port_scan_script` to `depends_on` lists for `null_resource.preflight`, `null_resource.apply`, and ensure destroy ordering remains compatible with `local_file.host_apply_script`

## Phase 7: Documentation and Artifacts

- [x] T7.1: Update `modules/pmacct/README.md` with `scan_ports` input, `ports` table, scanner lock/rotation/nmap/parser behavior, cron ordering, host prerequisites (`nmap`, `sudo`), managed paths, security notes, and validation instructions
- [x] T7.2: Update `modules/pmacct/.infrakit_context.md` files/resources/variables/runtime paths/data model/cron contract for scanner and `ports`
- [x] T7.3: Append update entry to `modules/pmacct/.infrakit_changelog.md` with track `pmacct-update-20261224-153513`, added/modified elements, and in-place state impact

## Phase 8: Validation and Testing

- [x] T8.1: Run `terraform fmt -check -recursive` from repository root
- [x] T8.2: Run isolated `terraform init -backend=false` and `terraform validate` on a temp copy of `modules/pmacct` respecting provider cache
- [x] T8.3: Render templates and run `bash -n` on rendered `pmacct-port-scan` and `host-apply.sh`, plus `sh -n` on rendered cron file
- [x] T8.4: Run functional lock tests: active PID exits `3` leaving lock/files untouched; stale/invalid lock removed; concurrent lock acquisition safe; lock removed on normal and error exit
- [x] T8.5: Run functional rotation/file tests: pending→checked overwrite, missing pending creates empty checked, ips→pending overwrite, missing ips non-zero without scan, empty/all-excluded pending skips nmap with exit `0`, symlink/non-regular rejection
- [x] T8.6: Run functional parser/SQLite tests with temp DB: all `open/tcp` entries extracted, closed/filtered ignored, insert then conflict update refreshes `checked_at`, existing `acct`/`peers` preserved
- [x] T8.7: Apply live module update using `-var 'pmacctd_config_path=/etc/pmacct/pmacctd-peer.conf'`, verify service active/enabled, cron includes scanner command and logger, scanner installed root-owned executable, `ports` table columns/PK valid, and existing SQLite data preserved

## Phase 9: Track Registry

- [x] T9.1: Update `.infrakit_tracks/tracks.md` status for `pmacct-update-20261224-153513` to `✅ done` after all validation and live verification pass
