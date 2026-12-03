variable "project" {
  description = "Project prefix for resource names."
  type        = string
}

variable "region" {
  description = "AWS region. Must match region in backend.hcl (the state bucket name embeds it too)."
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

variable "state_bucket_force_destroy" {
  description = "Let the state bucket be deleted with objects in it. Only the wipe runbook sets this."
  type        = bool
  default     = false
}
