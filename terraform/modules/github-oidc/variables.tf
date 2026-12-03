variable "project" {
  description = "Project prefix for role names."
  type        = string
}

variable "github_owner" {
  description = "GitHub organisation or user that owns the repository."
  type        = string
}

variable "github_repo" {
  description = "GitHub repository name."
  type        = string
}

variable "state_bucket_arn" {
  description = "ARN of the Terraform state bucket."
  type        = string
}

variable "deploy_key_secret_arn" {
  description = "ARN of the Secrets Manager secret holding the Flux deploy key."
  type        = string
}
