variable "region" {
  description = "AWS region where images are built and the evidence bucket lives."
  type        = string
  default     = "us-east-1"
}

variable "github_repository" {
  description = "Repository allowed to use the build role, as owner/name."
  type        = string
  default     = "dupsy-hub/golden-image-factory"

  validation {
    condition     = can(regex("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", var.github_repository))
    error_message = "github_repository must look like owner/name."
  }
}

variable "github_oidc_subject_prefix" {
  description = <<-EOT
    Start of the OIDC subject claim GitHub sends for this repository. It
    includes the owner and repository IDs, so a deleted repository cannot be
    re-created by someone else to take over the role. Look it up with:
    gh api repos/OWNER/REPO/actions/oidc/customization/sub --jq .sub_claim_prefix
  EOT
  type        = string

  validation {
    condition     = startswith(var.github_oidc_subject_prefix, "repo:")
    error_message = "github_oidc_subject_prefix must start with \"repo:\"."
  }
}

variable "build_environment" {
  description = "GitHub environment whose jobs may assume the build role. Limit it to the main branch in the repository settings."
  type        = string
  default     = "image-build"
}

variable "evidence_retention_days" {
  description = "How long SBOMs, scan reports and signatures are kept in the evidence bucket."
  type        = number
  default     = 365

  validation {
    condition     = var.evidence_retention_days >= 30
    error_message = "Keep evidence for at least 30 days."
  }
}
