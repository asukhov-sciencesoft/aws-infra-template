provider "aws" {
  region              = "eu-central-1"
  s3_use_path_style   = true
  allowed_account_ids = ["000000000000"]
}

variables {
  name = "tpl-dev"
}

run "network" {
  command = apply

  module {
    source = "../vpc"
  }
}

run "apply" {
  command = apply

  variables {
    vpc_id               = run.network.vpc_id
    subnet_ids           = run.network.private_subnet_ids
    admin_principal_arns = ["arn:aws:iam::000000000000:user/admin"]
  }

  # Emulator 1.0.1031 lacks AmazonEKSComputePolicy, AmazonEKSBlockStoragePolicy, AmazonEKSLoadBalancingPolicy, AmazonEKSNetworkingPolicy, AmazonEKSWorkerNodeMinimalPolicy and AmazonEC2ContainerRegistryPullOnly (related: aws/aws-emulator#708 (same failure, other policy); dedicated issue pending).
  override_resource {
    target = module.this.aws_iam_role_policy_attachment.this
  }

  override_resource {
    target = module.this.aws_iam_role_policy_attachment.eks_auto
  }
}

run "readback" {
  command = apply

  module {
    source = "./tests/readback"
  }

  variables {
    cluster_name = run.apply.cluster_name
  }

  assert {
    condition     = output.support_type == "STANDARD"
    error_message = "Upgrade policy must be STANDARD support."
  }

  assert {
    condition     = toset(output.log_types) == toset(["audit", "authenticator"])
    error_message = "Only audit and authenticator logs must be enabled."
  }

  assert {
    condition     = output.auto_mode
    error_message = "Auto Mode compute must be enabled."
  }

  assert {
    condition     = toset(output.node_pools) == toset(["system"])
    error_message = "Auto Mode must keep only the built-in system pool (general-purpose off, spec slice 3)."
  }

  assert {
    condition     = output.endpoint_public && output.endpoint_private
    error_message = "Both public and private API endpoints must be on."
  }

  assert {
    condition     = output.auth_mode == "API"
    error_message = "Authentication mode must be API."
  }

  assert {
    condition     = [for p in output.access_principals : p if !endswith(p, ":role/${run.apply.node_iam_role_name}")] == ["arn:aws:iam::000000000000:user/admin"]
    error_message = "The admin must be the only access entry apart from the Auto Mode node role (no cluster creator entry), got: ${jsonencode(output.access_principals)}."
  }

  assert {
    condition     = output.log_retention == 14
    error_message = "Control plane log retention must be 14 days."
  }
}

run "rejects_bad_admin_arn" {
  command = plan

  variables {
    vpc_id               = "vpc-00000000"
    subnet_ids           = ["subnet-00000000"]
    admin_principal_arns = ["admin"]
  }

  expect_failures = [var.admin_principal_arns]
}

run "rejects_empty_admin_list" {
  command = plan

  variables {
    vpc_id               = "vpc-00000000"
    subnet_ids           = ["subnet-00000000"]
    admin_principal_arns = []
  }

  expect_failures = [var.admin_principal_arns]
}
