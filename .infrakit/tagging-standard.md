# Tagging Standard

## Overview

This document defines mandatory tagging requirements for all resources managed by this project.

---

## Required Tags (ALL resources)

Every managed resource MUST include these tags:

| Tag Key | Value | Description |
|---------|-------|-------------|
| `managed-by` | `terraform` | Identifies the IaC tool managing this resource |
| `environment` | `prod` | Environment tier; this project has a single `prod` environment |

No additional project-specific required tags are defined.

---

## Optional Tags

No project-specific optional tags are defined.

---

## Enforcement

All managed resources MUST carry the required tags above. Missing required tags is a `HIGH` severity violation.

- Never submit infrastructure code without verifying required tags are applied
- Verify tag presence as part of every review and compliance check
- Use provider-level or module-level tag defaults where supported to avoid per-resource repetition

---

## Governance

- Tag keys and allowed values are defined here — do not introduce new required tags without updating this document
- Changes to required tags must be reflected in all affected modules and compositions
