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
  description = "ID of the extra control-plane security group created by the module. Not the one Auto Mode nodes and pods use; see cluster_primary_security_group_id."
  value       = module.this.cluster_security_group_id
}

output "cluster_primary_security_group_id" {
  description = "ID of the EKS-created primary cluster security group, used by Auto Mode nodes and pod ENIs."
  value       = module.this.cluster_primary_security_group_id
}

output "node_iam_role_name" {
  description = "Name of the Auto Mode node IAM role."
  value       = module.this.node_iam_role_name
}
