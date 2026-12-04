output "arn" {
  description = "Load balancer ARN."
  value       = module.this.arn
}

output "dns_name" {
  description = "Load balancer DNS name."
  value       = module.this.dns_name
}

output "target_group_arn" {
  description = "ARN of the frontend target group."
  value       = module.this.target_groups["frontend"].arn
}

output "security_group_id" {
  description = "ID of the load balancer security group."
  value       = module.this.security_group_id
}
