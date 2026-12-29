variable "name" {
  description = "Instance identifier."
  type        = string
}

variable "security_group_id" {
  description = "Database security group."
  type        = string
}

data "aws_db_instance" "this" {
  db_instance_identifier = var.name
}

data "aws_db_subnet_group" "this" {
  name = data.aws_db_instance.this.db_subnet_group
}

data "aws_vpc_security_group_rules" "ingress" {
  filter {
    name   = "group-id"
    values = [var.security_group_id]
  }
}

data "aws_vpc_security_group_rule" "ingress" {
  for_each               = toset(data.aws_vpc_security_group_rules.ingress.ids)
  security_group_rule_id = each.value
}

output "instance" {
  description = "The instance as read back."
  value       = data.aws_db_instance.this
}

output "subnet_ids" {
  description = "Subnets of the DB subnet group."
  value       = data.aws_db_subnet_group.this.subnet_ids
}

output "ingress_rules" {
  description = "Rules on the database security group."
  value       = values(data.aws_vpc_security_group_rule.ingress)
}
