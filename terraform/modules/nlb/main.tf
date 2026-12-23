module "this" {
  source  = "terraform-aws-modules/alb/aws"
  version = "10.5.1"

  name                             = var.name
  load_balancer_type               = "network"
  internal                         = true
  vpc_id                           = var.vpc_id
  subnets                          = var.subnet_ids
  enable_deletion_protection       = var.deletion_protection
  enable_cross_zone_load_balancing = true

  security_group_ingress_rules = {
    http = {
      from_port   = 80
      to_port     = 80
      ip_protocol = "tcp"
      cidr_ipv4   = var.vpc_cidr
    }
  }
  security_group_egress_rules = {
    vpc = {
      ip_protocol = "-1"
      cidr_ipv4   = var.vpc_cidr
    }
  }

  listeners = {
    http = {
      port     = 80
      protocol = "TCP"
      forward = {
        target_group_key = "frontend"
      }
    }
  }

  target_groups = {
    frontend = {
      protocol          = "TCP"
      port              = 80
      target_type       = "ip"
      create_attachment = false # slice 4's TargetGroupBinding registers the pods
      # Auto Mode's TargetGroupBinding is only granted IAM permission on target groups carrying this tag.
      tags                 = { "eks:eks-cluster-name" = var.cluster_name }
      deregistration_delay = 30
      health_check = {
        protocol          = "TCP"
        interval          = 10
        healthy_threshold = 2
      }
    }
  }
}
