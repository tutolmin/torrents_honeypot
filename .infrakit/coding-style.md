# Torrent Performance Optimization Terraform Coding Style Guide

> This document captures both universal Terraform standards (non-negotiable) and
> project-specific conventions for this platform.

All Terraform engineers **MUST** follow these standards when generating infrastructure code.

---

## 1. IaC Tool & Version

| Setting | Value |
|---------|-------|
| **Terraform Version** | `>= 1.6, < 2.0` (installed: 1.17.3) |
| **Primary Cloud Provider** | None — on-prem / bare metal single host (host-level rendering and orchestration) |
| **Provider Version(s)** | `hashicorp/local ~> 2.5`, `hashicorp/null ~> 3.2` |

<!-- Example:
| Terraform Version | >= 1.6.0 |
| Primary Cloud Provider | AWS |
| Provider Version(s) | hashicorp/aws ~> 5.0, hashicorp/random ~> 3.6 |
-->

---

## 2. File Organization

**Module directory structure:**

```text
.
├── main.tf
├── variables.tf
├── outputs.tf
├── versions.tf
├── terraform.tfvars
└── modules/
  └── <resource>/
    ├── main.tf
    ├── variables.tf
    ├── outputs.tf
    ├── versions.tf
    └── README.md
```

<!-- Example:
modules/
  database/
    main.tf
    variables.tf
    outputs.tf
    versions.tf
    README.md
  vpc/
    main.tf
    variables.tf
    outputs.tf
    versions.tf
    README.md
environments/
  dev/
    main.tf
    terraform.tfvars
  staging/
    main.tf
    terraform.tfvars
  prod/
    main.tf
    terraform.tfvars
-->

**Non-negotiable rules (apply to all projects):**
- **File separation**: Resources in `main.tf`, variables in `variables.tf`, outputs in `outputs.tf`, provider/version constraints in `versions.tf`.
- **One module per directory**: Never place multiple unrelated modules in the same directory.
- **No inline variables**: All variable declarations must be in `variables.tf`.
- **No inline outputs**: All output declarations must be in `outputs.tf`.

---

## 3. Naming Conventions

### Resources

| Element | Pattern | Example |
|---------|---------|---------|
| Resource name | `snake_case`, descriptive | `aws_db_instance.primary` |
| Variable name | `snake_case` | `var.database_instance_class` |
| Output name | `snake_case` | `database_endpoint` |
| Local value | `snake_case` | `local.common_tags` |
| Module call | `snake_case` | `module.database` |

### Identifier Pattern

**Project prefix**: none (kebab-case simple; no environment, team, or project prefix)

| Resource Category | Naming Pattern | Example |
|-------------------|----------------|---------|
| Host config files / drop-ins | `<name>` | `sysctl-file`, `nftables-file` |
| systemd units / drop-ins | `<name>` | `torrent-net-apply`, `nftables-dropin` |
| Host scripts | `<name>` | `net-tune-script`, `host-apply` |
| Advisory artifacts | `<name>` | `compose-suggestion` |

**Non-negotiable rules:**
- **snake_case** for all Terraform identifiers (resource names, variable names, output names).
- **kebab-case** for cloud resource names (the `name` argument passed to the cloud API).
- Use `var.name` or a caller-provided prefix in resource name arguments to avoid conflicts on multiple instantiations.

### API Versioning Policy

| Terraform | Policy |
|-----------|--------|
| `>= 1.6.0` | Minimum supported version; all modules set `required_version = ">= 1.6, < 2.0"`. Use the latest stable patch (currently 1.17.3). Minor upgrades are allowed after local `terraform init` and `terraform plan` validation; no major version bump without explicit review. |

<!-- Example:
>= 1.6.0: Minimum supported; use latest stable patch. All new modules must set required_version = ">= 1.6, < 2.0".
-->

---

## 4. Provider Configuration (MANDATORY STANDARDS)

### Required Provider Block

All modules **MUST** declare provider requirements in `versions.tf`:

```hcl
terraform {
  required_version = ">= 1.6, < 2.0"

  required_providers {
    local = {
      source  = "hashicorp/local"
      version = "~> 2.5"
    }
    null = {
      source  = "hashicorp/null"
      version = "~> 3.2"
    }
  }
}
```

Modules **MUST NOT** include `provider` or `backend` blocks; the live root configuration supplies them. Never use the `kreuzwerker/docker` provider — the Transmission container and its `settings.json` are managed by Portainer, not Terraform.

<!-- Example:
terraform {
  required_version = ">= 1.6, < 2.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}
-->

### Provider Pinning

**ALWAYS** use pessimistic constraint operator (`~>`) for provider versions:

- ✅ `~> 5.0` — allows patch updates only (5.0.x)
- ✅ `~> 5.0.3` — locks to 5.0.x, minimum 5.0.3
- ❌ `>= 5.0` — dangerous, allows major version bumps
- ❌ `= 5.0.3` — too strict, prevents security patches

### Metadata for Local/Null Resources

**Project standard**: `local_file` and `null_resource` do not support cloud tags. Define `local.required_metadata` once and render the required metadata as header comments in every generated host file, script, systemd unit/drop-in, and advisory artifact:

```hcl
locals {
  required_metadata = {
    "managed-by"  = "terraform"
    environment   = "prod"
    project       = "torrent-performance-optimization"
  }

  metadata_header = join("\n", [
    for k in sort(keys(local.required_metadata)) :
    "# ${k}=${local.required_metadata[k]}"
  ])
}

resource "local_file" "sysctl" {
  filename        = "/var/lib/torrent-opt/rendered/99-torrent.conf"
  content         = "${local.metadata_header}\n${templatefile("${path.module}/templates/sysctl.tftpl", { ... })}"
  file_permission = "0644"
}
```

---

## 5. Variable Declarations

### Required Fields

Every variable **MUST** have:

```hcl
variable "example" {
  description = "<What this variable controls and valid values>"
  type        = <explicit type>
  default     = <value or omit if required>
  # sensitive = true  # Add for passwords, tokens, keys
}
```

**Non-negotiable rules:**
- `description` is **MANDATORY** for all variables.
- `type` constraint is **MANDATORY** for all variables.
- Sensitive variables (passwords, tokens, API keys) **MUST** be marked `sensitive = true`.
- **NEVER** set a plaintext default for sensitive variables.
- Use `validation` blocks for constrained inputs (environments, sizes, regions).

### Validation Pattern

```hcl
variable "environment" {
  description = "Deployment environment: dev, staging, or prod"
  type        = string

  validation {
    condition     = contains(["dev", "staging", "prod"], var.environment)
    error_message = "environment must be one of: dev, staging, prod."
  }
}
```

---

## 6. Resource Tagging

**ALWAYS add tags/labels to resources that support them.**

### Required Tags (MANDATORY for all tagged resources)

Every tagged resource MUST include these tags (either via `default_tags`, `local.common_tags`, or explicitly):

| Tag Key | Value | Description |
|---------|-------|-------------|
| `managed-by` | `"terraform"` | Indicates resource is managed by Terraform |
| `environment` | `"prod"` | Deployment environment (single `prod` environment) |
| `project` | `"torrent-performance-optimization"` | Project identifier |

### Project-Specific Tags

In addition to the required tags above, this project requires:

| Tag Key | Value Source | Description |
|---------|-------------|-------------|
| _(none)_ | — | No project-specific tags beyond the baseline |

### Provider-Specific Tag Field

| Provider | Field | Notes |
|----------|-------|-------|
| **local / null** | Header comments in rendered files | No native tag support; render `local.required_metadata` as `# key=value` lines in every generated host artifact |
| **AWS** | `tags = {}` map or `default_tags` block | `default_tags` in provider is preferred (not used by this project) |
| **Azure** | `tags = {}` map | Per resource or resource group (not used by this project) |
| **GCP** | `labels = {}` map | GCP uses labels, not tags (not used by this project) |

### Recommended Local/Null Metadata Pattern

```hcl
locals {
  required_metadata = {
    managed-by  = "terraform"
    environment = "prod"
    project     = "torrent-performance-optimization"
  }

  metadata_header = join("\n", [
    for k in sort(keys(local.required_metadata)) :
    "# ${k}=${local.required_metadata[k]}"
  ])
}

# Render local_file content prefixed with local.metadata_header.
# null_resource actions require no metadata; generated files they install must include it.
```

---

## 7. Security Standards

### Non-Negotiable Rules

- **Secrets**: NEVER hardcode secrets, passwords, or API keys in any `.tf` file.
- **Secrets**: Use `sensitive = true` on all variables and outputs containing credentials.
- **Secrets**: Retrieve secrets at runtime from a secrets manager (AWS Secrets Manager, Azure Key Vault, GCP Secret Manager) or inject via environment variables (`TF_VAR_*`).
- **Public access**: NEVER default `publicly_accessible`, `public_network_access_enabled`, or equivalent arguments to `true`. Default to `false`; expose an explicit override variable.
- **Encryption**: ALWAYS enable encryption at rest for storage resources (S3, RDS, EBS, Azure Disk, GCS, etc.) in staging and prod.
- **Encryption in transit**: ALWAYS enforce TLS/HTTPS for endpoints; set `require_ssl = true` where applicable.

### Project-Specific Security Defaults

No project-specific security defaults are defined beyond the non-negotiable rules above; inherit from `.infrakit/context.md`, which records no specific security requirements.

---

## 8. Output Declarations

### Required Fields

Every output **MUST** have a `description`:

```hcl
output "database_endpoint" {
  description = "The DNS endpoint of the RDS instance"
  value       = aws_db_instance.primary.endpoint
  # sensitive = true  # Add for passwords, tokens, connection strings with credentials
}
```

**Non-negotiable rules:**
- `description` is **MANDATORY** for all outputs.
- Sensitive outputs (connection strings with passwords, tokens) **MUST** be marked `sensitive = true`.
- Output specific attributes (e.g., `aws_db_instance.primary.endpoint`) not full resource objects.

---

## 9. Backend Configuration

**Project standard**: `local` (state file in the project root; git-ignored)

Modules **MUST NOT** include a `backend` block; the live root configuration supplies the local backend:

```hcl
terraform {
  backend "local" {
    path = "terraform.tfstate"
  }
}
```

<!-- Example for S3:
terrain {
  backend "s3" {
    bucket         = "acme-terraform-state"
    key            = "modules/database/terraform.tfstate"
    region         = "us-east-1"
    dynamodb_table = "acme-terraform-locks"
    encrypt        = true
  }
}
-->

**Non-negotiable rules:**
- **NEVER** commit `terraform.tfstate` or `*.tfstate.backup` files to version control.
- Ensure `.gitignore` includes `*.tfstate`, `*.tfstate.backup`, `.terraform/`.
- Enable state encryption for all backends that support it.

---

## 10. Reference Example

```hcl
# versions.tf
terraform {
  required_version = ">= 1.6, < 2.0"

  required_providers {
    local = {
      source  = "hashicorp/local"
      version = "~> 2.5"
    }
    null = {
      source  = "hashicorp/null"
      version = "~> 3.2"
    }
  }
}

# variables.tf
variable "environment" {
  description = "Deployment environment: dev, staging, or prod"
  type        = string

  validation {
    condition     = contains(["dev", "staging", "prod"], var.environment)
    error_message = "environment must be one of: dev, staging, prod."
  }
}

variable "output_path" {
  description = "Absolute path for the rendered host file"
  type        = string
  default     = "/var/lib/torrent-opt/rendered/example.conf"
}

# main.tf
locals {
  required_metadata = {
    "managed-by" = "terraform"
    environment  = var.environment
    project      = "torrent-performance-optimization"
  }

  metadata_header = join("\n", [
    for k in sort(keys(local.required_metadata)) :
    "# ${k}=${local.required_metadata[k]}"
  ])
}

resource "local_file" "example" {
  filename        = var.output_path
  content         = "${local.metadata_header}\n# rendered configuration\n"
  file_permission = "0644"
}

resource "null_resource" "apply" {
  triggers = {
    rendered = local_file.example.content_sha256
  }

  provisioner "local-exec" {
    command = "install -m 0644 '${local_file.example.filename}' '/etc/example.conf'"
  }
}

# outputs.tf
output "rendered_path" {
  description = "Path to the rendered host file"
  value       = local_file.example.filename
}
```
