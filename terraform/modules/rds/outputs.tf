output "address" {
  description = "Database host name (no port)."
  value       = module.this.db_instance_address
}

output "db_name" {
  description = "Name of the initial database."
  value       = local.db_name
}

output "resource_id" {
  description = "DbiResourceId, used in rds-db:connect policies."
  value       = module.this.db_instance_resource_id
}

output "master_secret_arn" {
  description = "Secrets Manager ARN of the RDS-managed master credentials."
  value       = module.this.db_instance_master_user_secret_arn
}

output "security_group_id" {
  description = "Database security group ID."
  value       = aws_security_group.this.id
}
