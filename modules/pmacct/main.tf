locals {
  required_metadata = {
    "managed-by" = "terraform"
    environment  = "prod"
    project      = "torrent-performance-optimization"
  }

  metadata_header_hash = join("\n", [
    for key in sort(keys(local.required_metadata)) :
    "# ${key}=${local.required_metadata[key]}"
  ])

  metadata_header_bang = join("\n", [
    for key in sort(keys(local.required_metadata)) :
    "! ${key}=${local.required_metadata[key]}"
  ])

  metadata_header_sql = join("\n", [
    for key in sort(keys(local.required_metadata)) :
    "-- ${key}=${local.required_metadata[key]}"
  ])

  staging_dir = "/var/lib/pmacct/rendered"

  sqlite_dir_match = regex("^(.*)/[^/]+$", var.sqlite_db_path)[0]
  sqlite_db_dir    = local.sqlite_dir_match == "" ? "/" : local.sqlite_dir_match

  maintenance_script_path    = "/usr/local/sbin/pmacct-peer-maintenance"
  port_scan_script_path      = "/usr/local/sbin/pmacct-port-scan"
  ssh_scan_script_path       = "/usr/local/sbin/pmacct-ssh-scan"
  ssh_scan_parser_path       = "/usr/local/sbin/pmacct-ssh-scan-parse"
  targets_select_script_path = "/usr/local/sbin/pmacct-targets-select"
  ips_export_path            = "/tmp/ips.txt"
  cron_file_path             = "/etc/cron.d/pmacct-peer-maintenance"
  pmacctd_unit_path          = "/etc/systemd/system/pmacctd.service"
  state_file                 = "/var/lib/pmacct/state.json"

  runtime_state = jsondecode(null_resource.apply.id == "" ? "{}" : try(file(local.state_file), "{}"))

  managed_files = compact([
    var.pmacctd_config_path,
    local.maintenance_script_path,
    local.port_scan_script_path,
    local.ssh_scan_script_path,
    local.ssh_scan_parser_path,
    local.targets_select_script_path,
    local.cron_file_path,
    local.pmacctd_unit_path,
  ])
}

resource "local_file" "pmacctd_config" {
  filename = "${local.staging_dir}/pmacctd.conf"
  content = templatefile("${path.module}/templates/pmacctd.conf.tftpl", {
    metadata_header = local.metadata_header_bang
    interface       = var.interface
    peer_port       = var.peer_port
    sqlite_db_path  = var.sqlite_db_path
  })
  file_permission      = "0644"
  directory_permission = "0755"
}

resource "local_file" "pmacct_schema" {
  filename = "${local.staging_dir}/pmacct-schema.sql"
  content = templatefile("${path.module}/templates/pmacct-schema.sql.tftpl", {
    metadata_header = local.metadata_header_sql
  })
  file_permission      = "0644"
  directory_permission = "0755"
}

resource "local_file" "maintenance_script" {
  filename = "${local.staging_dir}/pmacct-peer-maintenance"
  content = templatefile("${path.module}/templates/pmacct-peer-maintenance.sh.tftpl", {
    metadata_header = local.metadata_header_hash
    sqlite_db_path  = var.sqlite_db_path
    retention_hours = var.retention_hours
  })
  file_permission      = "0755"
  directory_permission = "0755"
}

resource "local_file" "port_scan_script" {
  filename = "${local.staging_dir}/pmacct-port-scan"
  content = templatefile("${path.module}/templates/pmacct-port-scan.sh.tftpl", {
    metadata_header = local.metadata_header_hash
    sqlite_db_path  = var.sqlite_db_path
    scan_ports      = var.scan_ports
  })
  file_permission      = "0755"
  directory_permission = "0755"
}

resource "local_file" "ssh_scan_script" {
  filename = "${local.staging_dir}/pmacct-ssh-scan"
  content = templatefile("${path.module}/templates/pmacct-ssh-scan.sh.tftpl", {
    metadata_header      = local.metadata_header_hash
    sqlite_db_path       = var.sqlite_db_path
    ssh_scan_parser_path = local.ssh_scan_parser_path
  })
  file_permission      = "0755"
  directory_permission = "0755"
}

resource "local_file" "ssh_scan_parser" {
  filename = "${local.staging_dir}/pmacct-ssh-scan-parse"
  content = templatefile("${path.module}/templates/pmacct-ssh-scan-parse.py.tftpl", {
    metadata_header = local.metadata_header_hash
  })
  file_permission      = "0755"
  directory_permission = "0755"
}

resource "local_file" "targets_select_script" {
  filename = "${local.staging_dir}/pmacct-targets-select"
  content = templatefile("${path.module}/templates/pmacct-targets-select.sh.tftpl", {
    metadata_header = local.metadata_header_hash
    sqlite_db_path  = var.sqlite_db_path
  })
  file_permission      = "0755"
  directory_permission = "0755"
}

resource "local_file" "pmacctd_unit" {
  filename = "${local.staging_dir}/pmacctd.service"
  content = templatefile("${path.module}/templates/pmacctd.service.tftpl", {
    metadata_header     = local.metadata_header_hash
    pmacctd_config_path = var.pmacctd_config_path
    sqlite_db_dir       = local.sqlite_db_dir
  })
  file_permission      = "0644"
  directory_permission = "0755"
}

resource "local_file" "maintenance_cron" {
  filename = "${local.staging_dir}/pmacct-peer-maintenance.cron"
  content = templatefile("${path.module}/templates/pmacct-peer-maintenance.cron.tftpl", {
    metadata_header         = local.metadata_header_hash
    cleanup_schedule        = var.cleanup_schedule
    maintenance_script_path = local.maintenance_script_path
    port_scan_script_path   = local.port_scan_script_path
    ips_export_path         = local.ips_export_path
  })
  file_permission      = "0644"
  directory_permission = "0755"
}

resource "local_file" "host_apply_script" {
  filename = "${local.staging_dir}/host-apply.sh"
  content = templatefile("${path.module}/templates/host-apply.sh.tftpl", {
    metadata_header            = local.metadata_header_hash
    interface                  = var.interface
    peer_port                  = var.peer_port
    sqlite_db_path             = var.sqlite_db_path
    retention_hours            = var.retention_hours
    cleanup_schedule           = var.cleanup_schedule
    pmacctd_config_path        = var.pmacctd_config_path
    maintenance_script_path    = local.maintenance_script_path
    port_scan_script_path      = local.port_scan_script_path
    ssh_scan_script_path       = local.ssh_scan_script_path
    ssh_scan_parser_path       = local.ssh_scan_parser_path
    targets_select_script_path = local.targets_select_script_path
    ips_export_path            = local.ips_export_path
    cron_file_path             = local.cron_file_path
    pmacctd_unit_path          = local.pmacctd_unit_path
    state_file                 = local.state_file
  })
  file_permission      = "0755"
  directory_permission = "0755"
}

locals {
  apply_triggers = {
    host_apply_script          = local_file.host_apply_script.content_sha256
    pmacctd_config_path        = var.pmacctd_config_path
    interface                  = var.interface
    peer_port                  = tostring(var.peer_port)
    sqlite_db_path             = var.sqlite_db_path
    retention_hours            = tostring(var.retention_hours)
    cleanup_schedule           = var.cleanup_schedule
    scan_ports                 = var.scan_ports
    port_scan_script_path      = local.port_scan_script_path
    ssh_scan_script_path       = local.ssh_scan_script_path
    ssh_scan_parser_path       = local.ssh_scan_parser_path
    targets_select_script_path = local.targets_select_script_path
    pmacctd_config_rendered    = local_file.pmacctd_config.content_sha256
    pmacct_schema_rendered     = local_file.pmacct_schema.content_sha256
    maintenance_rendered       = local_file.maintenance_script.content_sha256
    port_scan_rendered         = local_file.port_scan_script.content_sha256
    ssh_scan_rendered          = local_file.ssh_scan_script.content_sha256
    ssh_scan_parser_rendered   = local_file.ssh_scan_parser.content_sha256
    targets_select_rendered    = local_file.targets_select_script.content_sha256
    pmacctd_unit_rendered      = local_file.pmacctd_unit.content_sha256
    maintenance_cron_rendered  = local_file.maintenance_cron.content_sha256
  }
}

resource "null_resource" "preflight" {
  triggers = local.apply_triggers

  provisioner "local-exec" {
    command = "/bin/bash '${local_file.host_apply_script.filename}' preflight"
  }

  depends_on = [
    local_file.pmacctd_config,
    local_file.pmacct_schema,
    local_file.maintenance_script,
    local_file.port_scan_script,
    local_file.ssh_scan_script,
    local_file.ssh_scan_parser,
    local_file.targets_select_script,
    local_file.pmacctd_unit,
    local_file.maintenance_cron,
    local_file.host_apply_script,
  ]
}

resource "null_resource" "apply" {
  triggers = merge(local.apply_triggers, {
    preflight_id = null_resource.preflight.id
  })

  provisioner "local-exec" {
    command = "/bin/bash '${local_file.host_apply_script.filename}' apply"
  }

  depends_on = [
    local_file.pmacctd_config,
    local_file.pmacct_schema,
    local_file.maintenance_script,
    local_file.port_scan_script,
    local_file.ssh_scan_script,
    local_file.ssh_scan_parser,
    local_file.targets_select_script,
    local_file.pmacctd_unit,
    local_file.maintenance_cron,
    local_file.host_apply_script,
    null_resource.preflight,
  ]
}

resource "null_resource" "destroy_pmacct" {
  triggers = {
    cleanup_script = "/var/lib/pmacct/rendered/host-apply.sh"
  }

  provisioner "local-exec" {
    when    = destroy
    command = "/bin/bash '/var/lib/pmacct/rendered/host-apply.sh' destroy"
  }

  depends_on = [
    local_file.host_apply_script,
    null_resource.apply,
  ]
}
