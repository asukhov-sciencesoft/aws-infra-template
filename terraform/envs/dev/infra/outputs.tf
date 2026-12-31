output "vpc_id" {
  description = "VPC ID."
  value       = module.vpc.vpc_id
}

output "private_subnet_ids" {
  description = "Private subnet IDs."
  value       = module.vpc.private_subnet_ids
}

output "isolated_subnet_ids" {
  description = "Isolated subnet IDs (no internet route), for RDS and Valkey."
  value       = module.vpc.isolated_subnet_ids
}

output "cluster_name" {
  description = "EKS cluster name."
  value       = module.eks.cluster_name
}

output "cluster_endpoint" {
  description = "EKS API endpoint."
  value       = module.eks.cluster_endpoint
}

output "cluster_primary_security_group_id" {
  description = "EKS primary cluster security group (nodes and pods); the NLB must be allowed to reach pods through it."
  value       = module.eks.cluster_primary_security_group_id
}

output "target_group_arn" {
  description = "NLB target group ARN, for a TargetGroupBinding."
  value       = module.nlb.target_group_arn
}

output "nlb_dns_name" {
  description = "Internal NLB DNS name."
  value       = module.nlb.dns_name
}

output "nlb_security_group_id" {
  description = "NLB security group ID."
  value       = module.nlb.security_group_id
}

output "alerts_topic_arn" {
  description = "SNS alerts topic ARN."
  value       = aws_sns_topic.alerts.arn
}

output "ecr_repository_urls" {
  description = "ECR repository URL per service."
  value       = { for k, m in module.ecr : k => m.repository_url }
}

output "vpc_cidr" {
  description = "VPC CIDR block."
  value       = module.vpc.vpc_cidr
}

output "tier" {
  description = "Capacity limits of the chosen size tier."
  value       = local.tiers[var.size_tier]
}

output "db_address" {
  description = "RDS host name (no port)."
  value       = module.rds.address
}

output "db_name" {
  description = "Name of the initial database."
  value       = module.rds.db_name
}

output "db_resource_id" {
  description = "RDS DbiResourceId, for rds-db:connect policies."
  value       = module.rds.resource_id
}

output "db_master_secret_arn" {
  description = "Secrets Manager ARN of the RDS-managed master credentials."
  value       = module.rds.master_secret_arn
}

output "cluster_certificate_authority_data" {
  description = "Base64-encoded EKS cluster CA certificate."
  value       = module.eks.cluster_certificate_authority_data
}
