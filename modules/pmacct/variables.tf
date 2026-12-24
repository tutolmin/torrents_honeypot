variable "interface" {
  description = "Network interface monitored by pmacctd"
  type        = string
  default     = "enp3s0"

  validation {
    condition     = can(regex("^[A-Za-z0-9_.-]{1,15}$", var.interface))
    error_message = "interface must be 1-15 characters of letters, digits, underscore, dot, or hyphen (Linux IFNAMSIZ-safe)."
  }
}

variable "peer_port" {
  description = "Destination TCP port used in the SYN-attempt BPF filter"
  type        = number
  default     = 51414

  validation {
    condition     = var.peer_port >= 1 && var.peer_port <= 65535 && floor(var.peer_port) == var.peer_port
    error_message = "peer_port must be an integer between 1 and 65535."
  }
}

variable "sqlite_db_path" {
  description = "Absolute path to the local SQLite database used by pmacctd and the maintenance utility"
  type        = string
  default     = "/var/lib/pmacct/peers.db"

  validation {
    condition = (
      can(regex("^/[A-Za-z0-9._/-]*[A-Za-z0-9._-]$", var.sqlite_db_path)) &&
      !can(regex("(^|/)\\.\\.(/|$)", var.sqlite_db_path))
    )
    error_message = "sqlite_db_path must be an absolute safe file path (letters, digits, dot, underscore, slash, hyphen), not ending in '/', and must not contain '..' path segments."
  }
}

variable "retention_hours" {
  description = "Number of hours to retain peer rows before maintenance cleanup"
  type        = number
  default     = 168

  validation {
    condition     = var.retention_hours >= 1 && var.retention_hours <= 8760 && floor(var.retention_hours) == var.retention_hours
    error_message = "retention_hours must be an integer between 1 and 8760."
  }
}

variable "cleanup_schedule" {
  description = "Five-field cron schedule for running maintenance/cleanup and reporting"
  type        = string
  default     = "15 * * * *"

  validation {
    condition = (
      length(regexall("\\S+", var.cleanup_schedule)) == 5 &&
      alltrue([
        for field in regexall("\\S+", var.cleanup_schedule) :
        can(regex("^[0-9A-Za-z*,/?-]+$", field))
      ])
    )
    error_message = "cleanup_schedule must contain exactly five whitespace-separated cron fields using only letters, digits, '*', ',', '/', '?' or '-'."
  }
}

variable "pmacctd_config_path" {
  description = "Absolute path for the rendered pmacctd configuration file"
  type        = string
  default     = "/etc/pmacct/pmacctd.conf"

  validation {
    condition = (
      can(regex("^/[A-Za-z0-9._/-]*[A-Za-z0-9._-]$", var.pmacctd_config_path)) &&
      !can(regex("(^|/)\\.\\.(/|$)", var.pmacctd_config_path))
    )
    error_message = "pmacctd_config_path must be an absolute safe file path (letters, digits, dot, underscore, slash, hyphen), not ending in '/', and must not contain '..' path segments."
  }
}

variable "scan_ports" {
  description = "Port specification passed to nmap -p by the cron port scanner (for example 22, 22,80,443, 8000-8100, or 22,80-82,443); no syntax validation is performed."
  type        = string
  default     = "22"
}
