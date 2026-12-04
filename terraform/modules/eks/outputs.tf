output "cluster_name" {
  description = "EKS cluster name."
  value       = module.this.cluster_name
}

output "cluster_endpoint" {
  description = "Kubernetes API server endpoint."
  value       = module.this.cluster_endpoint
}

output "cluster_certificate_authority_data" {
  description = "Base64-encoded cluster CA certificate."
  value       = module.this.cluster_certificate_authority_data
}

output "cluster_security_group_id" {
  description = "ID of the cluster security group created by the module."
  value       = module.this.cluster_security_group_id
}

output "node_iam_role_name" {
  description = "Name of the Auto Mode node IAM role."
  value       = module.this.node_iam_role_name
}
