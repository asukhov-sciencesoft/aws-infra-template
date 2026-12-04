output "vpc_id" {
  description = "VPC ID."
  value       = module.this.vpc_id
}

output "vpc_cidr" {
  description = "VPC CIDR block."
  value       = module.this.vpc_cidr_block
}

output "public_subnet_ids" {
  description = "Public subnet IDs (one per AZ)."
  value       = module.this.public_subnets
}

output "private_subnet_ids" {
  description = "Private subnet IDs (one per AZ), routed through NAT."
  value       = module.this.private_subnets
}

output "isolated_subnet_ids" {
  description = "Isolated subnet IDs (one per AZ), no internet route."
  value       = module.this.intra_subnets
}

output "isolated_route_table_ids" {
  description = "Route table IDs of the isolated subnets."
  value       = module.this.intra_route_table_ids
}

output "private_route_table_ids" {
  description = "Route table IDs of the private subnets."
  value       = module.this.private_route_table_ids
}

output "public_route_table_ids" {
  description = "Route table IDs of the public subnets."
  value       = module.this.public_route_table_ids
}
