provider "aws" {
  region              = "eu-central-1"
  s3_use_path_style   = true
  allowed_account_ids = ["000000000000"]
}

variables {
  project              = "tpl"
  aws_account_id       = "000000000000"
  admin_principal_arns = ["arn:aws:iam::000000000000:user/admin"]
  alert_email          = "alerts@example.com"
  github_owner         = "acme"
  github_repo          = "app"
  size_tier            = "S"
}

run "apply" {
  command = apply

  # Emulator 1.0.1031 lacks AmazonEKSComputePolicy, AmazonEKSBlockStoragePolicy, AmazonEKSLoadBalancingPolicy, AmazonEKSNetworkingPolicy, AmazonEKSWorkerNodeMinimalPolicy and AmazonEC2ContainerRegistryPullOnly (related: aws/aws-emulator#708 (same failure, other policy); dedicated issue pending).
  override_resource {
    target = module.eks.module.this.aws_iam_role_policy_attachment.this
  }

  override_resource {
    target = module.eks.module.this.aws_iam_role_policy_attachment.eks_auto
  }

  assert {
    condition     = output.cluster_name == "tpl-dev"
    error_message = "cluster name must be <project>-dev"
  }

  assert {
    condition     = keys(output.ecr_repository_urls) == ["backend", "frontend"]
    error_message = "one ECR repository per service"
  }

  assert {
    condition     = alltrue([for s, u in output.ecr_repository_urls : endswith(u, "/tpl-dev-${s}")])
    error_message = "ECR repositories must be named <project>-dev-<service>"
  }

  assert {
    condition     = aws_sns_topic.alerts.name == "tpl-dev-alerts"
    error_message = "alerts topic name"
  }

  assert {
    condition     = aws_sns_topic_subscription.email.protocol == "email"
    error_message = "subscription protocol"
  }

  assert {
    condition     = aws_sns_topic_subscription.email.endpoint == "alerts@example.com"
    error_message = "subscription endpoint"
  }

  assert {
    condition     = output.target_group_arn != ""
    error_message = "target group ARN must be set"
  }

  assert {
    condition     = output.vpc_id != ""
    error_message = "vpc_id must be set"
  }

  assert {
    condition     = length(output.isolated_subnet_ids) > 0
    error_message = "isolated_subnet_ids must be set"
  }

  assert {
    condition     = output.cluster_endpoint != ""
    error_message = "cluster_endpoint must be set"
  }

  assert {
    condition     = output.cluster_primary_security_group_id != ""
    error_message = "cluster_primary_security_group_id must be set"
  }

  assert {
    condition     = output.nlb_dns_name != ""
    error_message = "nlb_dns_name must be set"
  }

  assert {
    condition     = output.nlb_security_group_id != ""
    error_message = "nlb_security_group_id must be set"
  }

  assert {
    condition     = output.alerts_topic_arn != ""
    error_message = "alerts_topic_arn must be set"
  }

  assert {
    condition     = output.tier.nodepool_cpu_limit == 16
    error_message = "tier S must cap the node pool at 16 vCPU"
  }

  assert {
    condition     = output.tier.backend_hpa_min == 2 && output.tier.backend_hpa_max == 4
    error_message = "tier S must bound the backend HPA at 2-4"
  }

  assert {
    condition     = output.tier.rds_instance_class == "db.t4g.micro"
    error_message = "tier S must use db.t4g.micro"
  }

  assert {
    condition     = output.db_address != "" && output.db_name != "" && output.db_resource_id != "" && output.db_master_secret_arn != ""
    error_message = "db_address, db_name, db_resource_id and db_master_secret_arn must be set"
  }

  assert {
    condition     = module.rds.security_group_id != ""
    error_message = "RDS security group must be set"
  }

  assert {
    condition     = output.vpc_cidr == "10.20.0.0/16"
    error_message = "vpc_cidr must be the VPC CIDR"
  }

  assert {
    condition     = aws_vpc_security_group_ingress_rule.nlb_to_pods.from_port == 8080 && aws_vpc_security_group_ingress_rule.nlb_to_pods.to_port == 8080 && aws_vpc_security_group_ingress_rule.nlb_to_pods.ip_protocol == "tcp"
    error_message = "NLB to pods rule must be TCP 8080 only"
  }

  assert {
    condition     = aws_vpc_security_group_ingress_rule.nlb_to_pods.referenced_security_group_id == module.nlb.security_group_id
    error_message = "NLB to pods rule must come from the NLB security group"
  }

  assert {
    condition     = aws_vpc_security_group_ingress_rule.nlb_to_pods.security_group_id == module.eks.cluster_primary_security_group_id
    error_message = "NLB to pods rule must target the cluster primary security group"
  }

  assert {
    condition     = output.cluster_certificate_authority_data != ""
    error_message = "cluster_certificate_authority_data must be set"
  }
}

run "rejects_bad_account_id" {
  command = plan

  variables {
    aws_account_id = "123"
  }

  expect_failures = [var.aws_account_id]
}

run "rejects_bad_email" {
  command = plan

  variables {
    alert_email = "nope"
  }

  expect_failures = [var.alert_email]
}

run "rejects_bad_size_tier" {
  command = plan

  variables {
    size_tier = "XL"
  }

  expect_failures = [var.size_tier]
}
