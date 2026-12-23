# Project Context

## Project Information

| Property | Value |
|----------|-------|
| **Project Name** | Torrent Performance Optimization |
| **Cloud Provider** | On-prem / bare metal (single Docker host) |
| **Base API Group** | N/A (Terraform project) |
| **Environments** | prod |
| **Last Updated** | 2026-12-22 |

---

## Naming Conventions

| Resource Type | Convention | Example |
|---------------|------------|---------|
| Terraform Resource Name | kebab-case simple (resource label uses underscores per Terraform syntax) | `transmission_daemon`, `torrent_exporter` |
| Module Name | kebab-case simple | `transmission-daemon`, `torrent-exporter` |
| Managed Resource (host/container/volume) | kebab-case simple, no environment or team prefix | `transmission`, `transmission-config`, `torrent-data` |
| Variable Name | snake_case | `peer_limit_global`, `cache_size_mb` |
| Track Name | kebab-case with timestamp | `torrent-performance-20261222-120000` |

**Rule**: plain kebab-case descriptive names; do not add environment, team, or project prefixes. There is a single `prod` environment.

---

## API Groups

Not applicable — this is a Terraform project, not Crossplane.

---

## Cloud Provider Defaults

**Provider**: On-prem / bare metal

| Setting | Default Value |
|---------|---------------|
| Default Region | N/A (single host, LAN `192.168.0.38/24`) |
| Provider Package | TBD (Terraform ≥ 1.6.0; e.g. Docker provider when container resources are codified) |
| Provider Config Name | `default` |

---

## Security Standards

- No project-specific security requirements defined at this time.
- Baseline hygiene expectations still apply: no plaintext secrets in code, keep RPC authentication enabled, avoid unnecessary public exposure of management ports.

---

## Network Architecture

**Topology**: Single on-prem Docker host on LAN `192.168.0.0/24` behind a NAT router.

**Account Structure**:
Single host, no separate cloud accounts or tenants. All services (Transmission, Grafana, InfluxDB, exporters, MCP, Portainer, etc.) run as Docker containers on this host.

**VPC Strategy**:
N/A — no cloud VPCs. Docker bridge networks (e.g. `transmission_default`) and host networking are used on the single host.

**Connectivity**:
Host LAN address `192.168.0.38/24` (`enp3s0`), routed to the internet via the NAT router. Inbound BitTorrent peer port `51414` (TCP/UDP) is statically port-forwarded; RPC port `9091` is published on the host. No private-subnet isolation is configured beyond Docker's default bridge networks.

---

## DR & HA

**Data Protection**: Data on the HDD pool is protected by **SnapRAID with double parity** (two parity drives). This provides file-level protection against up to two simultaneous disk failures and allows recovery of lost or corrupted files via SnapRAID sync/check/fix.

- SnapRAID is parity-based data protection, **not** real-time replication or high availability.
- It covers the data disks in the pool; it is not a backup for the OS, Docker configuration, or the SnapRAID configuration itself.
- RPO is bounded by the most recent SnapRAID sync; RTO depends on disk replacement and recovery time.

| Requirement | Production | Staging | Dev |
|-------------|------------|---------|-----|
| RTO | Best-effort (no formal target); requires replacing failed disk(s) and restoring via SnapRAID | N/A | N/A |
| RPO | Best-effort (no formal target); data since the last SnapRAID sync is at risk | N/A | N/A |
| HA | None (single host, no failover); SnapRAID provides data protection only | N/A | N/A |

**Availability SLOs**: Single-host, best-effort only; no availability SLO. Downtime is expected during disk failure, disk replacement, or parity recovery.

---

## Architecture Decisions

- **IaC Tool**: Terraform v1.17.3 installed (`/usr/bin/terraform`), meeting the ≥ 1.6.0 requirement; local state; manual apply; no CI/CD pipeline; no GitOps controller.
- **Scope**: Single on-prem Docker host running the Transmission daemon and supporting observability containers; performance tuning of the daemon, container and OS kernel (sysctl).
- **State Management**: Local Terraform state file; no remote backend or state locking.
- **Deployment Workflow**: Manual `terraform plan` / `terraform apply`; direct deployment to the single `prod` host.
- **Environments**: `prod` only.

---

## Organization Standards

- All resources must follow the naming conventions above
- All managed resources must include required tags/labels (see `.infrakit/tagging-standard.md`)
- All production resources must meet security requirements above
- Connection secrets must be published for all resources that have endpoints
