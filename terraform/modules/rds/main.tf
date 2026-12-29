locals {
  # The only place the Postgres major lives; the parameter group family follows it.
  engine_major = "18"
  db_name      = "app"

  # Also exposed as outputs, so the tests can see them (the data source can't read them back).
  security = {
    iam_database_authentication_enabled = true
    auto_minor_version_upgrade          = true
    manage_master_user_password         = true
  }
}

resource "aws_security_group" "this" {
  name        = "${var.name}-rds"
  description = "RDS PostgreSQL ${var.name}"
  vpc_id      = var.vpc_id
}

resource "aws_vpc_security_group_ingress_rule" "postgres" {
  security_group_id            = aws_security_group.this.id
  referenced_security_group_id = var.allowed_security_group_id
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
  description                  = "PostgreSQL from the allowed security group"
}

module "this" {
  source  = "terraform-aws-modules/rds/aws"
  version = "7.2.2"

  identifier = var.name

  engine                = "postgres"
  engine_version        = local.engine_major
  family                = "postgres${local.engine_major}"
  major_engine_version  = local.engine_major
  instance_class        = var.instance_class
  allocated_storage     = 20
  max_allocated_storage = 100 # storage autoscaling, so a full disk never stops the database

  db_name  = local.db_name
  username = "dbadmin"
  port     = 5432

  manage_master_user_password         = local.security.manage_master_user_password
  iam_database_authentication_enabled = local.security.iam_database_authentication_enabled
  storage_encrypted                   = true
  publicly_accessible                 = false
  auto_minor_version_upgrade          = local.security.auto_minor_version_upgrade
  apply_immediately                   = true # dev template: a changed setting should not wait for the maintenance window

  create_db_subnet_group = true
  subnet_ids             = var.subnet_ids
  vpc_security_group_ids = [aws_security_group.this.id]

  create_db_option_group = false

  backup_retention_period  = 7
  delete_automated_backups = true

  multi_az            = var.multi_az
  deletion_protection = var.deletion_protection
  skip_final_snapshot = var.skip_final_snapshot
}
