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

variable "admin_principal_arns" {
  description = "IAM principals that get cluster-admin on EKS. Set in the gitignored account.auto.tfvars."
  type        = list(string)
}

variable "alert_email" {
  description = "Address subscribed to the alerts topic. Set in the gitignored account.auto.tfvars."
  type        = string

  validation {
    condition     = can(regex("^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$", var.alert_email))
    error_message = "alert_email must be an email address."
  }
}

variable "endpoint_public_access_cidrs" {
  description = "CIDRs allowed to reach the public EKS API endpoint."
  type        = list(string)
  default     = ["0.0.0.0/0"]
}
