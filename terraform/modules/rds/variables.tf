variable "name" {
  description = "Instance identifier and name prefix."
  type        = string
}

variable "vpc_id" {
  description = "VPC the database security group is created in."
  type        = string
}

variable "subnet_ids" {
  description = "Subnets of the DB subnet group (isolated, no internet route)."
  type        = list(string)
}

variable "allowed_security_group_id" {
  description = "The only security group allowed to reach the database (TCP 5432)."
  type        = string
}

variable "instance_class" {
  description = "RDS instance class, for example db.t4g.micro."
  type        = string
}

variable "multi_az" {
  description = "Run a standby in a second AZ. No default: every environment states it."
  type        = bool
}

variable "deletion_protection" {
  description = "Refuse to delete the instance. No default: every environment states it."
  type        = bool
}

variable "skip_final_snapshot" {
  description = "Skip the final snapshot on delete. No default: every environment states it."
  type        = bool
}
