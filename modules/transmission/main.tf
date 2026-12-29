locals {
  required_metadata = {
    "managed-by" = "terraform"
    environment  = "prod"
    project      = "torrent-performance-optimization"
  }

  metadata_header = "# managed-by=${local.required_metadata["managed-by"]} environment=${local.required_metadata["environment"]} project=${local.required_metadata["project"]}"

  staging_dir      = "/var/lib/torrent-opt/rendered"
  net_tune_enabled = var.manage_ethtool || var.manage_tc || var.manage_traffic_shaping

  nftables_parts  = split(" ", var.nftables_table)
  nftables_family = local.nftables_parts[0]
  nftables_name   = local.nftables_parts[1]

  rpc_allowed_cidrs_v4 = [
    for cidr in var.rpc_allowed_cidrs : cidr if !can(regex(":", cidr))
  ]
  rpc_allowed_cidrs_v6 = [
    for cidr in var.rpc_allowed_cidrs : cidr if can(regex(":", cidr))
  ]

  compose_suggestion_target  = can(regex("^/", var.compose_suggestion_path)) ? var.compose_suggestion_path : "${path.cwd}/${trimprefix(var.compose_suggestion_path, "./")}"
  settings_suggestion_target = can(regex("^/", var.settings_suggestion_path)) ? var.settings_suggestion_path : "${path.cwd}/${trimprefix(var.settings_suggestion_path, "./")}"

  nftables_dropin_path = "/etc/systemd/system/nftables.service.d/10-torrent-opt.conf"
  net_tune_script_path = "/usr/local/sbin/torrent-net-apply"
  net_tune_unit_path   = "/etc/systemd/system/torrent-net-apply.service"

  runtime_state = jsondecode(null_resource.apply.id == "" ? "{}" : try(file("/var/lib/torrent-opt/state.json"), "{}"))

  managed_files = compact(concat(
    var.manage_sysctl ? [var.sysctl_file] : [],
    var.manage_nftables ? [var.nftables_file, local.nftables_dropin_path] : [],
    local.net_tune_enabled ? [local.net_tune_script_path, local.net_tune_unit_path] : [],
    var.render_compose_suggestion ? [var.compose_suggestion_path] : [],
    var.render_settings_suggestion ? [var.settings_suggestion_path] : []
  ))
}

resource "local_file" "sysctl" {
  count = var.manage_sysctl ? 1 : 0

  filename = "${local.staging_dir}/99-torrent.conf"
  content = templatefile("${path.module}/templates/sysctl.tftpl", {
    metadata_header = local.metadata_header
    settings        = var.sysctl_settings
  })
  file_permission      = "0644"
  directory_permission = "0755"
}

resource "local_file" "nftables" {
  count = var.manage_nftables ? 1 : 0

  filename = "${local.staging_dir}/torrent-opt.nft"
  content = templatefile("${path.module}/templates/nftables.tftpl", {
    metadata_header       = local.metadata_header
    family                = local.nftables_family
    name                  = local.nftables_name
    peer_port             = var.peer_port
    rpc_port              = var.rpc_port
    rpc_allowed_cidrs_v4  = local.rpc_allowed_cidrs_v4
    rpc_allowed_cidrs_v6  = local.rpc_allowed_cidrs_v6
    enable_syn_rate_limit = var.enable_syn_rate_limit
  })
  file_permission      = "0644"
  directory_permission = "0755"
}

resource "local_file" "nftables_dropin" {
  count = var.manage_nftables ? 1 : 0

  filename = "${local.staging_dir}/10-torrent-opt.conf"
  content = templatefile("${path.module}/templates/nftables-dropin.conf.tftpl", {
    metadata_header = local.metadata_header
    nftables_file   = var.nftables_file
  })
  file_permission      = "0644"
  directory_permission = "0755"
}

resource "local_file" "net_tune_script" {
  count = local.net_tune_enabled ? 1 : 0

  filename = "${local.staging_dir}/torrent-net-apply"
  content = templatefile("${path.module}/templates/net-apply.sh.tftpl", {
    metadata_header                     = local.metadata_header
    interface                           = var.interface
    peer_port                           = var.peer_port
    tc_qdisc                            = var.tc_qdisc
    manage_ethtool                      = var.manage_ethtool
    manage_tc                           = var.manage_tc
    manage_traffic_shaping              = var.manage_traffic_shaping
    traffic_shaping_burst_mb            = var.traffic_shaping_burst_mb
    traffic_shaping_rate_kbit           = var.traffic_shaping_rate_kbit
    traffic_shaping_aggregate_rate_mbit = var.traffic_shaping_aggregate_rate_mbit
    traffic_shaping_buckets             = var.traffic_shaping_buckets
    ethtool_ring_rx                     = var.ethtool_ring_rx
    ethtool_ring_tx                     = var.ethtool_ring_tx
    ethtool_features                    = var.ethtool_features
    ethtool_adaptive_coalescing         = var.ethtool_adaptive_coalescing
  })
  file_permission      = "0755"
  directory_permission = "0755"
}

resource "local_file" "net_tune_service" {
  count = local.net_tune_enabled ? 1 : 0

  filename = "${local.staging_dir}/torrent-net-apply.service"
  content = templatefile("${path.module}/templates/net-apply.service.tftpl", {
    metadata_header = local.metadata_header
    interface       = var.interface
  })
  file_permission      = "0644"
  directory_permission = "0755"
}

resource "local_file" "compose_suggestion" {
  count = var.render_compose_suggestion ? 1 : 0

  filename = "${local.staging_dir}/transmission-compose.suggested.yml"
  content = templatefile("${path.module}/templates/compose-suggestion.yml.tftpl", {
    metadata_header    = local.metadata_header
    network_mode       = var.suggested_network_mode
    mem_limit_mb       = var.suggested_mem_limit_mb
    mem_reservation_mb = var.suggested_mem_reservation_mb
    cpu_shares         = var.suggested_cpu_shares
    blkio_weight       = var.suggested_blkio_weight
    oom_score_adj      = var.suggested_oom_score_adj
    nofile_soft        = var.suggested_nofile_soft
    nofile_hard        = var.suggested_nofile_hard
    log_max_size       = var.suggested_log_max_size
    log_max_file       = var.suggested_log_max_file
  })
  file_permission      = "0644"
  directory_permission = "0755"
}

resource "local_file" "settings_suggestion" {
  count = var.render_settings_suggestion ? 1 : 0

  filename = "${local.staging_dir}/transmission-settings.suggested.json"
  content = templatefile("${path.module}/templates/settings-suggestion.json.tftpl", {
    daemon_settings_file             = var.daemon_settings_file
    required_metadata                = local.required_metadata
    suggested_cache_size_mb          = var.suggested_cache_size_mb
    suggested_download_queue_size    = var.suggested_download_queue_size
    suggested_peer_limit_global      = var.suggested_peer_limit_global
    suggested_peer_limit_per_torrent = var.suggested_peer_limit_per_torrent
    peer_port                        = var.peer_port
    rpc_port                         = var.rpc_port
  })
  file_permission      = "0644"
  directory_permission = "0755"
}

resource "local_file" "host_apply_script" {
  filename = "${local.staging_dir}/torrent-host-apply.sh"
  content = templatefile("${path.module}/templates/host-apply.sh.tftpl", {
    metadata_header                     = local.metadata_header
    interface                           = var.interface
    peer_port                           = var.peer_port
    rpc_port                            = var.rpc_port
    manage_sysctl                       = var.manage_sysctl
    manage_nftables                     = var.manage_nftables
    manage_ethtool                      = var.manage_ethtool
    manage_tc                           = var.manage_tc
    manage_traffic_shaping              = var.manage_traffic_shaping
    traffic_shaping_burst_mb            = var.traffic_shaping_burst_mb
    traffic_shaping_rate_kbit           = var.traffic_shaping_rate_kbit
    traffic_shaping_aggregate_rate_mbit = var.traffic_shaping_aggregate_rate_mbit
    traffic_shaping_buckets             = var.traffic_shaping_buckets
    render_compose_suggestion           = var.render_compose_suggestion
    render_settings_suggestion          = var.render_settings_suggestion
    backup_existing                     = var.backup_existing
    sysctl_file                         = var.sysctl_file
    sysctl_settings                     = var.sysctl_settings
    nftables_file                       = var.nftables_file
    nft_family                          = local.nftables_family
    nft_name                            = local.nftables_name
    rpc_allowed_cidrs                   = var.rpc_allowed_cidrs
    tc_qdisc                            = var.tc_qdisc
    ethtool_ring_rx                     = var.ethtool_ring_rx
    ethtool_ring_tx                     = var.ethtool_ring_tx
    ethtool_features                    = var.ethtool_features
    ethtool_adaptive_coalescing         = var.ethtool_adaptive_coalescing
    compose_suggestion_target           = local.compose_suggestion_target
    settings_suggestion_target          = local.settings_suggestion_target
    daemon_settings_file                = var.daemon_settings_file
  })
  file_permission      = "0755"
  directory_permission = "0755"
}

locals {
  apply_triggers = {
    host_apply_script                   = local_file.host_apply_script.content_sha256
    manage_sysctl                       = tostring(var.manage_sysctl)
    manage_nftables                     = tostring(var.manage_nftables)
    manage_ethtool                      = tostring(var.manage_ethtool)
    manage_tc                           = tostring(var.manage_tc)
    manage_traffic_shaping              = tostring(var.manage_traffic_shaping)
    traffic_shaping_burst_mb            = tostring(var.traffic_shaping_burst_mb)
    traffic_shaping_rate_kbit           = tostring(var.traffic_shaping_rate_kbit)
    traffic_shaping_aggregate_rate_mbit = tostring(var.traffic_shaping_aggregate_rate_mbit)
    traffic_shaping_buckets             = tostring(var.traffic_shaping_buckets)
    render_compose_suggestion           = tostring(var.render_compose_suggestion)
    backup_existing                     = tostring(var.backup_existing)
    interface                           = var.interface
    peer_port                           = tostring(var.peer_port)
    rpc_port                            = tostring(var.rpc_port)
    sysctl_file                         = var.sysctl_file
    sysctl_settings                     = jsonencode(var.sysctl_settings)
    nftables_file                       = var.nftables_file
    nftables_table                      = var.nftables_table
    rpc_allowed_cidrs                   = jsonencode(var.rpc_allowed_cidrs)
    enable_syn_rate_limit               = tostring(var.enable_syn_rate_limit)
    ethtool_ring_rx                     = var.ethtool_ring_rx
    ethtool_ring_tx                     = var.ethtool_ring_tx
    ethtool_features                    = jsonencode(var.ethtool_features)
    ethtool_adaptive_coalescing         = tostring(var.ethtool_adaptive_coalescing)
    tc_qdisc                            = var.tc_qdisc
    compose_suggestion_path             = var.compose_suggestion_path
    compose_suggestion_target           = local.compose_suggestion_target
    suggested_network_mode              = var.suggested_network_mode
    suggested_nofile_soft               = tostring(var.suggested_nofile_soft)
    suggested_nofile_hard               = tostring(var.suggested_nofile_hard)
    suggested_log_max_size              = var.suggested_log_max_size
    suggested_log_max_file              = tostring(var.suggested_log_max_file)
    suggested_mem_limit_mb              = tostring(var.suggested_mem_limit_mb)
    suggested_mem_reservation_mb        = tostring(var.suggested_mem_reservation_mb)
    suggested_cpu_shares                = tostring(var.suggested_cpu_shares)
    suggested_blkio_weight              = tostring(var.suggested_blkio_weight)
    suggested_oom_score_adj             = tostring(var.suggested_oom_score_adj)
    render_settings_suggestion          = tostring(var.render_settings_suggestion)
    settings_suggestion_path            = var.settings_suggestion_path
    settings_suggestion_target          = local.settings_suggestion_target
    daemon_settings_file                = var.daemon_settings_file
    suggested_cache_size_mb             = tostring(var.suggested_cache_size_mb)
    suggested_peer_limit_global         = tostring(var.suggested_peer_limit_global)
    suggested_peer_limit_per_torrent    = tostring(var.suggested_peer_limit_per_torrent)
    suggested_download_queue_size       = tostring(var.suggested_download_queue_size)
    sysctl_rendered                     = try(local_file.sysctl[0].content_sha256, "")
    nftables_rendered                   = try(local_file.nftables[0].content_sha256, "")
    nftables_dropin_rendered            = try(local_file.nftables_dropin[0].content_sha256, "")
    net_tune_rendered                   = try(local_file.net_tune_script[0].content_sha256, "")
    net_service_rendered                = try(local_file.net_tune_service[0].content_sha256, "")
    compose_rendered                    = try(local_file.compose_suggestion[0].content_sha256, "")
    settings_suggestion_rendered        = try(local_file.settings_suggestion[0].content_sha256, "")
  }
}

resource "null_resource" "preflight" {
  triggers = local.apply_triggers

  provisioner "local-exec" {
    command = "/bin/bash '${local_file.host_apply_script.filename}' preflight"
  }

  depends_on = [
    local_file.sysctl,
    local_file.nftables,
    local_file.nftables_dropin,
    local_file.net_tune_script,
    local_file.net_tune_service,
    local_file.compose_suggestion,
    local_file.settings_suggestion,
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
    local_file.sysctl,
    local_file.nftables,
    local_file.nftables_dropin,
    local_file.net_tune_script,
    local_file.net_tune_service,
    local_file.compose_suggestion,
    local_file.settings_suggestion,
    local_file.host_apply_script,
    null_resource.preflight,
  ]
}

resource "null_resource" "destroy_traffic_shaping" {
  triggers = {
    cleanup_script = "/var/lib/torrent-opt/rendered/torrent-host-apply.sh"
  }

  provisioner "local-exec" {
    when    = destroy
    command = "/bin/bash '/var/lib/torrent-opt/rendered/torrent-host-apply.sh' destroy"
  }

  depends_on = [
    local_file.host_apply_script,
    null_resource.apply,
  ]
}
