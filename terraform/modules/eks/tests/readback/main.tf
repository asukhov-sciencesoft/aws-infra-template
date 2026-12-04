variable "cluster_name" {
  description = "EKS cluster name."
  type        = string
}

data "aws_eks_cluster" "this" {
  name = var.cluster_name
}

# The provider has no plural access-entry data source; the CLI (same emulator env) lists them all,
# so a stray creator entry shows up here.
data "external" "access_entries" {
  program = ["aws", "eks", "list-access-entries", "--cluster-name", var.cluster_name, "--query", "{arns: join(',', accessEntries)}", "--output", "json"]
}

data "aws_cloudwatch_log_group" "this" {
  name = "/aws/eks/${var.cluster_name}/cluster"
}

output "support_type" {
  description = "Upgrade policy support type."
  value       = data.aws_eks_cluster.this.upgrade_policy[0].support_type
}

output "log_types" {
  description = "Enabled control plane log types."
  value       = data.aws_eks_cluster.this.enabled_cluster_log_types
}

output "auto_mode" {
  description = "Whether Auto Mode compute is enabled."
  value       = data.aws_eks_cluster.this.compute_config[0].enabled
}

output "node_pools" {
  description = "Auto Mode built-in node pools."
  value       = data.aws_eks_cluster.this.compute_config[0].node_pools
}

output "endpoint_public" {
  description = "Public API endpoint flag."
  value       = data.aws_eks_cluster.this.vpc_config[0].endpoint_public_access
}

output "endpoint_private" {
  description = "Private API endpoint flag."
  value       = data.aws_eks_cluster.this.vpc_config[0].endpoint_private_access
}

output "auth_mode" {
  description = "Cluster authentication mode."
  value       = data.aws_eks_cluster.this.access_config[0].authentication_mode
}

output "access_principals" {
  description = "Principal ARNs of every access entry on the cluster."
  value       = [for a in split(",", data.external.access_entries.result.arns) : a if a != ""] # a tuple, so it compares equal to a literal list
}

output "log_retention" {
  description = "Retention in days of the control plane log group."
  value       = data.aws_cloudwatch_log_group.this.retention_in_days
}
