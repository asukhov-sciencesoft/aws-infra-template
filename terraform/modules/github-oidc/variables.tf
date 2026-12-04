variable "project" {
  description = "Project prefix for role names."
  type        = string
}

variable "subject_prefix" {
  description = "Repo part of the GitHub OIDC sub claim, in GitHub's immutable format: repo:<owner>@<owner_id>/<repo>@<repo_id>."
  type        = string

  validation {
    condition     = can(regex("^repo:[^/@*]+@[0-9]+/[^/@*:]+@[0-9]+$", var.subject_prefix))
    error_message = "subject_prefix must look like repo:<owner>@<owner_id>/<repo>@<repo_id>."
  }
}

variable "state_bucket_arn" {
  description = "ARN of the Terraform state bucket."
  type        = string
}

variable "deploy_key_secret_arn" {
  description = "ARN of the Secrets Manager secret holding the Flux deploy key."
  type        = string
}
