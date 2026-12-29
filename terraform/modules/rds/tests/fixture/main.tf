variable "vpc_id" {
  description = "VPC to create the stand-in client security group in."
  type        = string
}

resource "aws_security_group" "client" {
  name        = "tpl-dev-rds-test-client"
  description = "Stand-in for the cluster primary security group"
  vpc_id      = var.vpc_id
}

output "security_group_id" {
  description = "Client security group ID."
  value       = aws_security_group.client.id
}
