output "pmacctd_config_path" {
  description = "Path to the managed pmacctd configuration file."
  value       = var.pmacctd_config_path
}

output "sqlite_db_path" {
  description = "Path to the local SQLite database used by pmacctd and the maintenance utility."
  value       = var.sqlite_db_path
}

output "maintenance_script_path" {
  description = "Path to the maintenance script that ingests raw rows, prunes peers, and reports counts."
  value       = local.maintenance_script_path
}

output "cron_file_path" {
  description = "Path to the managed cron file that schedules maintenance."
  value       = local.cron_file_path
}

output "cleanup_schedule" {
  description = "Applied five-field cron schedule for maintenance/cleanup."
  value       = try(local.runtime_state.cleanup_schedule, var.cleanup_schedule)
  depends_on  = [null_resource.apply]
}

output "retention_hours" {
  description = "Applied retention period in hours before peer rows are pruned."
  value       = try(local.runtime_state.retention_hours, var.retention_hours)
  depends_on  = [null_resource.apply]
}

output "pmacctd_service_enabled" {
  description = "True when the pmacctd systemd service is enabled for boot-time capture."
  value       = try(local.runtime_state.pmacctd_service_enabled, false)
  depends_on  = [null_resource.apply]
}

output "host_changes_applied" {
  description = "True when all enabled host changes were applied and verified successfully."
  value       = try(local.runtime_state.host_changes_applied, false)
  depends_on  = [null_resource.apply]
}

output "managed_files" {
  description = "All persistent module-managed files (configuration, maintenance script, port scanner, SSH scan utility, SSH parser helper, targets selection utility, cron file, and systemd unit)."
  value       = local.managed_files
}
