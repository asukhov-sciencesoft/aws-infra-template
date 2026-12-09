variable "name" {
  description = "Cluster name, also the prefix of its resources."
  type        = string
}

variable "vpc_id" {
  description = "VPC the cluster lives in."
  type        = string
}

variable "subnet_ids" {
  description = "Subnets for the control plane ENIs and Auto Mode nodes."
  type        = list(string)
}

# When standard support ends, EKS auto-upgrades the cluster: bump this default first, or the next plan tries to downgrade.
variable "kubernetes_version" {
  description = "Kubernetes version of the control plane."
  type        = string
  default     = "1.37"
}

variable "endpoint_public_access_cidrs" {
  description = "CIDRs allowed to reach the public API endpoint."
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

variable "admin_principal_arns" {
  description = "IAM user or role ARNs that get cluster-admin access entries."
  type        = list(string)

  validation {
    condition     = length(var.admin_principal_arns) > 0 && alltrue([for a in var.admin_principal_arns : can(regex("^arn:aws:iam::[0-9]{12}:(user|role)/.+$", a))])
    error_message = "admin_principal_arns must be a non-empty list of IAM user or role ARNs (arn:aws:iam::<12-digit account>:user/... or :role/...)."
  }
}

variable "node_pools" {
  description = "Built-in Auto Mode pools; keep `system` on, since the `default` NodeClass the custom pool uses exists only while a built-in pool is enabled."
  type        = list(string)
  default     = ["system"]
}
