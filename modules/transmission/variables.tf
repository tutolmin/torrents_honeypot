variable "interface" {
  description = "Host network interface to tune with ethtool and tc"
  type        = string
  default     = "enp4s0"

  validation {
    condition     = can(regex("^[A-Za-z0-9_.-]{1,15}$", var.interface))
    error_message = "interface must be 1-15 characters of letters, digits, underscore, dot, or hyphen (Linux IFNAMSIZ-safe)."
  }
}

variable "peer_port" {
  description = "BitTorrent peer port allowed inbound (TCP and UDP)"
  type        = number
  default     = 51414

  validation {
    condition     = var.peer_port >= 1 && var.peer_port <= 65535 && floor(var.peer_port) == var.peer_port
    error_message = "peer_port must be an integer between 1 and 65535."
  }
}

variable "rpc_port" {
  description = "Transmission RPC port restricted to allowed source CIDRs"
  type        = number
  default     = 9091

  validation {
    condition     = var.rpc_port >= 1 && var.rpc_port <= 65535 && floor(var.rpc_port) == var.rpc_port
    error_message = "rpc_port must be an integer between 1 and 65535."
  }
}

variable "manage_sysctl" {
  description = "Render and apply host sysctl tuning"
  type        = bool
  default     = true
}

variable "manage_nftables" {
  description = "Render and apply the module-owned nftables table and boot persistence"
  type        = bool
  default     = true
}

variable "manage_ethtool" {
  description = "Apply ethtool ring size, offload, and coalescing settings"
  type        = bool
  default     = true
}

variable "manage_tc" {
  description = "Set the root tc queueing discipline on the interface"
  type        = bool
  default     = true
}

variable "manage_traffic_shaping" {
  description = "Enable static tc egress traffic shaping for matching IPv4 Transmission peer traffic; independent of manage_tc and owns the root qdisc when enabled"
  type        = bool
  default     = true
}

variable "render_compose_suggestion" {
  description = "Render and install the advisory Compose file for Portainer"
  type        = bool
  default     = true
}

variable "backup_existing" {
  description = "Back up existing managed files before changing them"
  type        = bool
  default     = true
}

variable "sysctl_file" {
  description = "Absolute path of the managed sysctl drop-in file"
  type        = string
  default     = "/etc/sysctl.d/99-torrent.conf"

  validation {
    condition     = can(regex("^/[A-Za-z0-9._/-]+$", var.sysctl_file))
    error_message = "sysctl_file must be an absolute path containing only letters, digits, dot, underscore, slash, and hyphen."
  }
}

variable "sysctl_settings" {
  description = "Kernel parameters to write and apply (sysctl key = value)"
  type        = map(string)
  default = {
    "net.core.somaxconn"                 = "16384"
    "net.ipv4.tcp_max_syn_backlog"       = "8192"
    "net.core.netdev_max_backlog"        = "8192"
    "net.core.rmem_max"                  = "16777216"
    "net.core.wmem_max"                  = "16777216"
    "net.ipv4.tcp_rmem"                  = "4096 131072 16777216"
    "net.ipv4.tcp_wmem"                  = "4096 65536 16777216"
    "net.ipv4.tcp_slow_start_after_idle" = "0"
    "net.ipv4.tcp_mtu_probing"           = "1"
    "net.ipv4.tcp_fin_timeout"           = "15"
    "net.ipv4.tcp_tw_reuse"              = "1"
    "net.ipv4.ip_local_port_range"       = "10240 65535"
    "net.ipv4.tcp_max_tw_buckets"        = "262144"
    "vm.swappiness"                      = "10"
    "vm.dirty_background_ratio"          = "5"
    "vm.dirty_ratio"                     = "10"
  }

  validation {
    condition = alltrue([
      for key, value in var.sysctl_settings :
      can(regex("^[a-z0-9_.-]+$", key)) && can(regex("^[A-Za-z0-9 _.,:-]*$", value))
    ])
    error_message = "sysctl_settings keys must match ^[a-z0-9_.-]+$ and values must contain only safe characters (letters, digits, space, underscore, dot, comma, colon, hyphen)."
  }
}

variable "nftables_file" {
  description = "Absolute path of the managed nftables rules file"
  type        = string
  default     = "/etc/nftables.d/torrent-opt.nft"

  validation {
    condition     = can(regex("^/[A-Za-z0-9._/-]+$", var.nftables_file))
    error_message = "nftables_file must be an absolute path containing only letters, digits, dot, underscore, slash, and hyphen."
  }
}

variable "nftables_table" {
  description = "Family and name of the module-owned nftables table (for example, inet torrent_opt)"
  type        = string
  default     = "inet torrent_opt"

  validation {
    condition     = can(regex("^(inet|ip|ip6|arp|bridge) [A-Za-z0-9_-]+$", var.nftables_table))
    error_message = "nftables_table must be '<family> <name>' where family is inet, ip, ip6, arp, or bridge."
  }
}

variable "rpc_allowed_cidrs" {
  description = "Source CIDRs permitted to reach the Transmission RPC port"
  type        = list(string)
  default     = ["127.0.0.1/8", "192.168.0.0/24"]

  validation {
    condition = length(var.rpc_allowed_cidrs) > 0 && alltrue([
      for cidr in var.rpc_allowed_cidrs : can(cidrhost(cidr, 0))
    ])
    error_message = "rpc_allowed_cidrs must be a non-empty list of valid IPv4 or IPv6 CIDRs."
  }
}

variable "enable_syn_rate_limit" {
  description = "Enable optional SYN rate limiting for the peer port"
  type        = bool
  default     = false
}

variable "ethtool_ring_rx" {
  description = "Requested RX ring size, or \"max\" to use the adapter's pre-set maximum (preflight-checked)"
  type        = string
  default     = "max"

  validation {
    condition     = var.ethtool_ring_rx == "max" || can(regex("^[1-9][0-9]*$", var.ethtool_ring_rx))
    error_message = "ethtool_ring_rx must be \"max\" or a positive integer."
  }
}

variable "ethtool_ring_tx" {
  description = "Requested TX ring size, or \"max\" to use the adapter's pre-set maximum (preflight-checked)"
  type        = string
  default     = "max"

  validation {
    condition     = var.ethtool_ring_tx == "max" || can(regex("^[1-9][0-9]*$", var.ethtool_ring_tx))
    error_message = "ethtool_ring_tx must be \"max\" or a positive integer."
  }
}

variable "ethtool_features" {
  description = "NIC offload features to enable or disable (supported keys: gro, gso, tso, rx, tx, sg)"
  type        = map(bool)
  default = {
    gro = true
    gso = true
    tso = true
    rx  = true
    tx  = true
    sg  = true
  }

  validation {
    condition = alltrue([
      for feature in keys(var.ethtool_features) :
      contains(["gro", "gso", "tso", "rx", "tx", "sg"], feature)
    ])
    error_message = "ethtool_features keys must be a subset of: gro, gso, tso, rx, tx, sg."
  }
}

variable "ethtool_adaptive_coalescing" {
  description = "Enable adapter adaptive RX/TX interrupt coalescing (false disables it)"
  type        = bool
  default     = true
}

variable "tc_qdisc" {
  description = "Root queueing discipline to apply to the interface when traffic shaping is disabled"
  type        = string
  default     = "fq_codel"

  validation {
    condition     = contains(["fq_codel", "fq"], var.tc_qdisc)
    error_message = "tc_qdisc must be either fq_codel or fq."
  }
}

variable "traffic_shaping_burst_mb" {
  description = "Per-hash-bucket initial token-bucket burst allowance in MB; limited to 1-8 by current kernel TBF burst handling"
  type        = number
  default     = 8

  validation {
    condition     = var.traffic_shaping_burst_mb >= 1 && var.traffic_shaping_burst_mb <= 8 && floor(var.traffic_shaping_burst_mb) == var.traffic_shaping_burst_mb
    error_message = "traffic_shaping_burst_mb must be an integer between 1 and 8 aligned to current kernel TBF burst limits."
  }
}

variable "traffic_shaping_rate_kbit" {
  description = "Per-hash-bucket sustained egress rate in kbit/s after the initial burst"
  type        = number
  default     = 256

  validation {
    condition     = var.traffic_shaping_rate_kbit >= 1 && var.traffic_shaping_rate_kbit <= 10000000 && floor(var.traffic_shaping_rate_kbit) == var.traffic_shaping_rate_kbit
    error_message = "traffic_shaping_rate_kbit must be an integer between 1 and 10000000."
  }
}

variable "traffic_shaping_aggregate_rate_mbit" {
  description = "Aggregate egress ceiling in Mbit/s across all shaped Transmission traffic combined"
  type        = number
  default     = 300

  validation {
    condition     = var.traffic_shaping_aggregate_rate_mbit >= 1 && var.traffic_shaping_aggregate_rate_mbit <= 100000 && floor(var.traffic_shaping_aggregate_rate_mbit) == var.traffic_shaping_aggregate_rate_mbit
    error_message = "traffic_shaping_aggregate_rate_mbit must be an integer between 1 and 100000."
  }
}

variable "traffic_shaping_buckets" {
  description = "Fixed number of destination-IPv4 hash buckets for per-peer token buckets; colliding addresses share bucket state"
  type        = number
  default     = 1024

  validation {
    condition     = var.traffic_shaping_buckets >= 1 && var.traffic_shaping_buckets <= 8192 && floor(var.traffic_shaping_buckets) == var.traffic_shaping_buckets
    error_message = "traffic_shaping_buckets must be an integer between 1 and 8192."
  }
}

variable "compose_suggestion_path" {
  description = "Path of the advisory Portainer Compose suggestion file"
  type        = string
  default     = "./rendered/transmission-compose.suggested.yml"

  validation {
    condition     = can(regex("^[A-Za-z0-9._/-]+$", var.compose_suggestion_path))
    error_message = "compose_suggestion_path must contain only letters, digits, dot, underscore, slash, and hyphen."
  }
}

variable "suggested_network_mode" {
  description = "Recommended container network mode in the advisory Compose suggestion"
  type        = string
  default     = "host"

  validation {
    condition     = contains(["host", "bridge"], var.suggested_network_mode)
    error_message = "suggested_network_mode must be either host or bridge."
  }
}

variable "suggested_nofile_soft" {
  description = "Recommended soft nofile ulimit in the advisory Compose suggestion"
  type        = number
  default     = 131072

  validation {
    condition     = var.suggested_nofile_soft >= 1 && var.suggested_nofile_soft <= 1048576 && floor(var.suggested_nofile_soft) == var.suggested_nofile_soft
    error_message = "suggested_nofile_soft must be an integer between 1 and 1048576."
  }
}

variable "suggested_nofile_hard" {
  description = "Recommended hard nofile ulimit in the advisory Compose suggestion"
  type        = number
  default     = 131072

  validation {
    condition     = var.suggested_nofile_hard >= 1 && var.suggested_nofile_hard <= 1048576 && floor(var.suggested_nofile_hard) == var.suggested_nofile_hard
    error_message = "suggested_nofile_hard must be an integer between 1 and 1048576."
  }
}

variable "suggested_log_max_size" {
  description = "Recommended Docker log rotation size in the advisory Compose suggestion"
  type        = string
  default     = "10m"

  validation {
    condition     = can(regex("^[0-9]+[kKmMgG]?$", var.suggested_log_max_size))
    error_message = "suggested_log_max_size must be a number optionally followed by k, m, or g."
  }
}

variable "suggested_log_max_file" {
  description = "Recommended Docker log rotation file count in the advisory Compose suggestion"
  type        = number
  default     = 3

  validation {
    condition     = var.suggested_log_max_file >= 1 && var.suggested_log_max_file <= 100 && floor(var.suggested_log_max_file) == var.suggested_log_max_file
    error_message = "suggested_log_max_file must be an integer between 1 and 100."
  }
}

variable "suggested_mem_limit_mb" {
  description = "Recommended Docker Compose mem_limit for the advisory Transmission service, in MB (rendered as <n>m); 8192 caps it at half of a 16 GB host"
  type        = number
  default     = 8192

  validation {
    condition     = var.suggested_mem_limit_mb >= 512 && var.suggested_mem_limit_mb <= 65536 && floor(var.suggested_mem_limit_mb) == var.suggested_mem_limit_mb
    error_message = "suggested_mem_limit_mb must be an integer between 512 and 65536."
  }
}

variable "suggested_mem_reservation_mb" {
  description = "Recommended Docker Compose mem_reservation for the advisory Transmission service, in MB (soft memory guarantee under host pressure; keep <= suggested_mem_limit_mb)"
  type        = number
  default     = 4096

  validation {
    condition     = var.suggested_mem_reservation_mb >= 256 && var.suggested_mem_reservation_mb <= 65536 && floor(var.suggested_mem_reservation_mb) == var.suggested_mem_reservation_mb
    error_message = "suggested_mem_reservation_mb must be an integer between 256 and 65536."
  }
}

variable "suggested_cpu_shares" {
  description = "Recommended Docker Compose cpu_shares relative CPU weight for Transmission; Docker default is 1024, so 2048 gives it roughly twice the relative share of default-weight containers without a hard cap"
  type        = number
  default     = 2048

  validation {
    condition     = var.suggested_cpu_shares >= 2 && var.suggested_cpu_shares <= 262144 && floor(var.suggested_cpu_shares) == var.suggested_cpu_shares
    error_message = "suggested_cpu_shares must be an integer between 2 and 262144."
  }
}

variable "suggested_blkio_weight" {
  description = "Recommended Docker Compose blkio_config.weight for relative block-I/O priority; Compose default is 500, range 10-1000"
  type        = number
  default     = 1000

  validation {
    condition     = var.suggested_blkio_weight >= 10 && var.suggested_blkio_weight <= 1000 && floor(var.suggested_blkio_weight) == var.suggested_blkio_weight
    error_message = "suggested_blkio_weight must be an integer between 10 and 1000."
  }
}

variable "suggested_oom_score_adj" {
  description = "Recommended Docker Compose oom_score_adj for Transmission; lower values make it less likely to be OOM-killed under host memory pressure (-1000 to 1000)"
  type        = number
  default     = -500

  validation {
    condition     = var.suggested_oom_score_adj >= -1000 && var.suggested_oom_score_adj <= 1000 && floor(var.suggested_oom_score_adj) == var.suggested_oom_score_adj
    error_message = "suggested_oom_score_adj must be an integer between -1000 and 1000."
  }
}

variable "render_settings_suggestion" {
  description = "Render and install the advisory Transmission daemon settings suggestion JSON file"
  type        = bool
  default     = true
}

variable "settings_suggestion_path" {
  description = "Path of the advisory Transmission daemon settings suggestion JSON file"
  type        = string
  default     = "./rendered/transmission-settings.suggested.json"

  validation {
    condition     = can(regex("^[A-Za-z0-9._/-]+$", var.settings_suggestion_path))
    error_message = "settings_suggestion_path must contain only letters, digits, dot, underscore, slash, and hyphen."
  }
}

variable "daemon_settings_file" {
  description = "Absolute path of the Portainer-managed Transmission daemon settings.json referenced by the advisory suggestion; never read, modified, or output by Terraform"
  type        = string
  default     = "/opt/containers/transmission/data/settings.json"

  validation {
    condition     = can(regex("^/[A-Za-z0-9._/-]+$", var.daemon_settings_file))
    error_message = "daemon_settings_file must be an absolute path containing only letters, digits, dot, underscore, slash, and hyphen."
  }
}

variable "suggested_cache_size_mb" {
  description = "Suggested Transmission cache-size-mb value in the advisory daemon settings suggestion; 4096 MiB uses ~25% of a 16 GB host for disk-I/O batching (larger caches can hold more unwritten data if the daemon crashes; tune to storage and RAM constraints)"
  type        = number
  default     = 4096

  validation {
    condition     = var.suggested_cache_size_mb >= 64 && var.suggested_cache_size_mb <= 65536 && floor(var.suggested_cache_size_mb) == var.suggested_cache_size_mb
    error_message = "suggested_cache_size_mb must be an integer between 64 and 65536."
  }
}

variable "suggested_peer_limit_global" {
  description = "Suggested Transmission peer-limit-global value in the advisory daemon settings suggestion"
  type        = number
  default     = 500

  validation {
    condition     = var.suggested_peer_limit_global >= 10 && var.suggested_peer_limit_global <= 100000 && floor(var.suggested_peer_limit_global) == var.suggested_peer_limit_global
    error_message = "suggested_peer_limit_global must be an integer between 10 and 100000."
  }
}

variable "suggested_peer_limit_per_torrent" {
  description = "Suggested Transmission peer-limit-per-torrent value in the advisory daemon settings suggestion"
  type        = number
  default     = 100

  validation {
    condition     = var.suggested_peer_limit_per_torrent >= 5 && var.suggested_peer_limit_per_torrent <= 5000 && floor(var.suggested_peer_limit_per_torrent) == var.suggested_peer_limit_per_torrent
    error_message = "suggested_peer_limit_per_torrent must be an integer between 5 and 5000."
  }
}

variable "suggested_download_queue_size" {
  description = "Suggested Transmission download-queue-size value in the advisory daemon settings suggestion"
  type        = number
  default     = 10

  validation {
    condition     = var.suggested_download_queue_size >= 1 && var.suggested_download_queue_size <= 100 && floor(var.suggested_download_queue_size) == var.suggested_download_queue_size
    error_message = "suggested_download_queue_size must be an integer between 1 and 100."
  }
}
