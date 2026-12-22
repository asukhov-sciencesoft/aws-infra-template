variable "project" {
  description = "Project name; prefix of every resource name."
  type        = string
}

variable "region" {
  description = "AWS region."
  type        = string
  default     = "eu-central-1"
}

variable "aws_account_id" {
  description = "The only AWS account this root may touch. Set in the gitignored account.auto.tfvars."
  type        = string

  validation {
    condition     = can(regex("^[0-9]{12}$", var.aws_account_id))
    error_message = "aws_account_id must be a 12-digit AWS account ID."
  }
}

variable "github_owner" {
  description = "GitHub organisation or user that owns the repository."
  type        = string
}

variable "github_repo" {
  description = "GitHub repository name."
  type        = string
}

variable "flux_branch" {
  description = "Branch Flux syncs from. Override with TF_VAR_flux_branch to test unmerged gitops/ changes."
  type        = string
  default     = "master"

  validation {
    condition     = length(var.flux_branch) > 0
    error_message = "flux_branch must not be empty."
  }
}
