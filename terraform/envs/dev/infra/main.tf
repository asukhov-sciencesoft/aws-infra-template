provider "aws" {
  region              = var.region
  allowed_account_ids = [var.aws_account_id]

  default_tags {
    tags = {
      project    = var.project
      env        = "dev"
      managed-by = "terraform"
      repo       = "${var.github_owner}/${var.github_repo}"
    }
  }
}

locals {
  name = "${var.project}-dev"

  # Slice 6 adds Valkey fields per tier.
  tiers = {
    S = { nodepool_cpu_limit = 16, backend_hpa_min = 2, backend_hpa_max = 4, rds_instance_class = "db.t4g.micro" }
    M = { nodepool_cpu_limit = 32, backend_hpa_min = 2, backend_hpa_max = 8, rds_instance_class = "db.t4g.medium" }
    L = { nodepool_cpu_limit = 64, backend_hpa_min = 3, backend_hpa_max = 16, rds_instance_class = "db.m7g.large" }
  }
}

module "vpc" {
  source = "../../../modules/vpc"

  name = local.name
}

module "eks" {
  source = "../../../modules/eks"

  name                         = local.name
  vpc_id                       = module.vpc.vpc_id
  subnet_ids                   = module.vpc.private_subnet_ids
  admin_principal_arns         = var.admin_principal_arns
  endpoint_public_access_cidrs = var.endpoint_public_access_cidrs
}

module "nlb" {
  source = "../../../modules/nlb"

  name         = local.name
  vpc_id       = module.vpc.vpc_id
  vpc_cidr     = module.vpc.vpc_cidr
  subnet_ids   = module.vpc.private_subnet_ids
  cluster_name = module.eks.cluster_name
}

module "ecr" {
  source   = "../../../modules/ecr"
  for_each = toset(["frontend", "backend"])

  name         = "${local.name}-${each.key}"
  force_delete = true
}

module "rds" {
  source = "../../../modules/rds"

  name                      = local.name
  vpc_id                    = module.vpc.vpc_id
  subnet_ids                = module.vpc.isolated_subnet_ids
  allowed_security_group_id = module.eks.cluster_primary_security_group_id
  instance_class            = local.tiers[var.size_tier].rds_instance_class
  multi_az                  = false
  deletion_protection       = false
  skip_final_snapshot       = true
}

# CloudWatch alarms and Budgets can't publish to a topic encrypted with the AWS-managed aws/sns key.
#trivy:ignore:AWS-0095
resource "aws_sns_topic" "alerts" {
  name = "${local.name}-alerts"
}

resource "aws_sns_topic_subscription" "email" {
  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "email"
  endpoint  = var.alert_email
}

# Auto Mode's TargetGroupBinding doesn't open security groups.
resource "aws_vpc_security_group_ingress_rule" "nlb_to_pods" {
  security_group_id            = module.eks.cluster_primary_security_group_id
  referenced_security_group_id = module.nlb.security_group_id
  ip_protocol                  = "tcp"
  from_port                    = 8080
  to_port                      = 8080
  description                  = "NLB to frontend pods (TargetGroupBinding)"
}
