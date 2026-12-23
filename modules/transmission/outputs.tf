output "sysctl_file_path" {
  description = "Path to the managed sysctl drop-in file, or empty when sysctl management is disabled."
  value       = var.manage_sysctl ? var.sysctl_file : ""
}

output "sysctl_checksum" {
  description = "SHA-256 checksum of the rendered sysctl drop-in file, or empty when sysctl management is disabled."
  value       = try(local_file.sysctl[0].content_sha256, "")
}

output "nftables_file_path" {
  description = "Path to the managed nftables rules file, or empty when nftables management is disabled."
  value       = var.manage_nftables ? var.nftables_file : ""
}

output "nftables_checksum" {
  description = "SHA-256 checksum of the rendered nftables rules file, or empty when nftables management is disabled."
  value       = try(local_file.nftables[0].content_sha256, "")
}

output "nftables_service_enabled" {
  description = "True when nftables.service is enabled and configured to load the module table at boot."
  value       = try(local.runtime_state.nftables_service_enabled, false)
  depends_on  = [null_resource.apply]
}

output "net_tune_script_path" {
  description = "Path to the managed ethtool/tc/traffic-shaping apply script, or empty when ethtool, tc, and traffic shaping management are all disabled."
  value       = local.net_tune_enabled ? local.net_tune_script_path : ""
}

output "net_tune_service_enabled" {
  description = "True when torrent-net-apply.service is installed and enabled for boot-time persistence."
  value       = try(local.runtime_state.net_tune_service_enabled, false)
  depends_on  = [null_resource.apply]
}

output "compose_suggestion_path" {
  description = "Path to the advisory Compose suggestion file for Portainer, or empty when rendering is disabled."
  value       = var.render_compose_suggestion ? var.compose_suggestion_path : ""
}

output "compose_suggestion_checksum" {
  description = "SHA-256 checksum of the rendered advisory Compose suggestion, or empty when rendering is disabled."
  value       = try(local_file.compose_suggestion[0].content_sha256, "")
}

output "settings_suggestion_path" {
  description = "Path to the advisory Transmission daemon settings suggestion JSON file, or empty when rendering is disabled."
  value       = var.render_settings_suggestion ? var.settings_suggestion_path : ""
}

output "settings_suggestion_checksum" {
  description = "SHA-256 checksum of the rendered advisory Transmission daemon settings suggestion JSON, or empty when rendering is disabled."
  value       = try(local_file.settings_suggestion[0].content_sha256, "")
}

output "ethtool_ring_rx" {
  description = "Effective configured RX ring size on the interface, or 0 when ethtool management is disabled."
  value       = try(local.runtime_state.ethtool_ring_rx, 0)
  depends_on  = [null_resource.apply]
}

output "ethtool_ring_tx" {
  description = "Effective configured TX ring size on the interface, or 0 when ethtool management is disabled."
  value       = try(local.runtime_state.ethtool_ring_tx, 0)
  depends_on  = [null_resource.apply]
}

output "ethtool_applied" {
  description = "Whether ethtool ring, offload, and coalescing settings were successfully applied."
  value       = try(local.runtime_state.ethtool_applied, false)
  depends_on  = [null_resource.apply]
}

output "tc_qdisc_applied" {
  description = "Effective root queueing discipline applied to the interface (prio while traffic shaping is active), or empty when both tc management and traffic shaping are disabled."
  value       = try(local.runtime_state.tc_qdisc_applied, "")
  depends_on  = [null_resource.apply]
}

output "traffic_shaping_applied" {
  description = "True when the static tc traffic shaping hierarchy is installed and verified for matching IPv4 Transmission peer traffic."
  value       = try(local.runtime_state.traffic_shaping_applied, false)
  depends_on  = [null_resource.apply]
}

output "host_changes_applied" {
  description = "True when all enabled host changes were applied and verified successfully."
  value       = try(local.runtime_state.host_changes_applied, false)
  depends_on  = [null_resource.apply]
}

output "managed_files" {
  description = "All persistent files managed by the module for enabled subsystems, including advisory suggestions when enabled; never includes the Portainer-managed settings.json."
  value       = local.managed_files
}
