data "aws_availability_zones" "available" {
  state = "available"

  # Local Zones are opt-in and must never be picked
  filter {
    name   = "opt-in-status"
    values = ["opt-in-not-required"]
  }
}

data "aws_region" "current" {}

locals {
  azs = slice(data.aws_availability_zones.available.names, 0, 3)
}

module "this" {
  source  = "terraform-aws-modules/vpc/aws"
  version = "6.9.0"

  name = var.name
  cidr = var.cidr
  azs  = local.azs

  private_subnets = [for i in range(3) : cidrsubnet(var.cidr, 3, i)]
  public_subnets  = [for i in range(3) : cidrsubnet(var.cidr, 8, 96 + i)]
  # intra subnets get no default route, so RDS/Valkey stay unreachable from the internet
  intra_subnets = [for i in range(3) : cidrsubnet(var.cidr, 8, 100 + i)]

  enable_nat_gateway     = true
  single_nat_gateway     = var.single_nat_gateway
  one_nat_gateway_per_az = !var.single_nat_gateway

  map_public_ip_on_launch = false
  enable_dns_hostnames    = true
}

resource "aws_vpc_endpoint" "s3" {
  vpc_id            = module.this.vpc_id
  service_name      = "com.amazonaws.${data.aws_region.current.region}.s3"
  vpc_endpoint_type = "Gateway"
  route_table_ids   = module.this.private_route_table_ids
}
