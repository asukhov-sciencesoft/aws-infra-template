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
    vpc_id       = run.network.vpc_id
    vpc_cidr     = run.network.vpc_cidr
    subnet_ids   = run.network.private_subnet_ids
    cluster_name = "tpl-dev"
  }
}

run "readback" {
  command = apply

  module {
    source = "./tests/readback"
  }

  variables {
    arn              = run.apply.arn
    target_group_arn = run.apply.target_group_arn
  }

  assert {
    condition     = output.internal
    error_message = "NLB must be internal."
  }

  assert {
    condition     = output.load_balancer_type == "network"
    error_message = "Must be a network load balancer."
  }

  assert {
    condition     = !output.deletion_protection
    error_message = "Deletion protection must default to off."
  }

  assert {
    condition     = output.cross_zone
    error_message = "Cross-zone load balancing must be on."
  }

  assert {
    condition     = output.listener_protocol == "TCP"
    error_message = "Listener must be TCP."
  }

  assert {
    condition     = output.listener_target_group_arn == run.apply.target_group_arn
    error_message = "Listener must forward to the frontend target group."
  }

  assert {
    condition     = output.tg_protocol == "TCP"
    error_message = "Target group must be TCP."
  }

  assert {
    condition     = output.tg_target_type == "ip"
    error_message = "Target group must use IP targets."
  }

  assert {
    condition     = output.tg_health_check_protocol == "TCP"
    error_message = "Health check must be TCP."
  }

  assert {
    condition     = output.tg_health_check_interval == 10 && output.tg_health_check_healthy_threshold == 2
    error_message = "Health check must run every 10s with a healthy threshold of 2."
  }

  assert {
    condition     = tonumber(output.tg_deregistration_delay) == 30
    error_message = "Deregistration delay must be 30s."
  }

  assert {
    condition     = output.tg_tags["eks:eks-cluster-name"] == "tpl-dev"
    error_message = "Target group must carry the eks:eks-cluster-name tag for Auto Mode's TargetGroupBinding."
  }
}
