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

output "multi_az" {
  description = "Whether a standby runs in a second AZ."
  value       = var.multi_az
}

output "deletion_protection" {
  description = "Whether the instance refuses deletion."
  value       = var.deletion_protection
}

output "skip_final_snapshot" {
  description = "Whether the final snapshot is skipped on delete."
  value       = var.skip_final_snapshot
}

output "iam_database_authentication_enabled" {
  description = "Whether IAM database authentication is on."
  value       = local.security.iam_database_authentication_enabled
}

output "auto_minor_version_upgrade" {
  description = "Whether minor engine upgrades are applied automatically."
  value       = local.security.auto_minor_version_upgrade
}

output "manage_master_user_password" {
  description = "Whether RDS manages the master password in Secrets Manager."
  value       = local.security.manage_master_user_password
}
