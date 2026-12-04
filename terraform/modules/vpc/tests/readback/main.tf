variable "isolated_route_table_ids" {
  description = "Route tables of the isolated subnets."
  type        = list(string)
}

variable "vpc_id" {
  description = "VPC to look the S3 endpoint up in."
  type        = string
}

variable "private_route_table_ids" {
  description = "Route tables of the private subnets (NAT control)."
  type        = list(string)
}

variable "public_route_table_ids" {
  description = "Route tables of the public subnets (IGW control)."
  type        = list(string)
}

locals {
  tier_ids = {
    isolated = var.isolated_route_table_ids
    private  = var.private_route_table_ids
    public   = var.public_route_table_ids
  }
  tier_table_keys = flatten([for tier, ids in local.tier_ids : [for id in ids : "${tier}/${id}"]])
}

data "aws_route_table" "this" {
  for_each       = toset(local.tier_table_keys)
  route_table_id = split("/", each.value)[1]
}

data "aws_vpc_endpoint" "s3" {
  vpc_id       = var.vpc_id
  service_name = "com.amazonaws.eu-central-1.s3"
}

locals {
  # One collection expression for every tier. "local" is the implicit in-VPC route, not a gateway target.
  targets = {
    for tier, ids in local.tier_ids : tier => flatten([
      for id in ids : [
        for r in data.aws_route_table.this["${tier}/${id}"].routes : [
          for t in [r.gateway_id, r.nat_gateway_id, r.transit_gateway_id, r.vpc_peering_connection_id, r.network_interface_id] : t if t != "" && t != "local"
        ]
      ]
    ])
  }
}

output "isolated_tables_read" {
  description = "Number of isolated route tables actually read."
  value       = length([for k in local.tier_table_keys : k if startswith(k, "isolated/")])
}

output "isolated_routes" {
  description = "Gateway/NAT/other route targets of the isolated route tables, excluding local."
  value       = local.targets["isolated"]
}

output "private_routes" {
  description = "Route targets of the private route tables (NAT control)."
  value       = local.targets["private"]
}

output "public_routes" {
  description = "Route targets of the public route tables (IGW control)."
  value       = local.targets["public"]
}

output "s3_endpoint_type" {
  description = "Type of the S3 endpoint as read back."
  value       = data.aws_vpc_endpoint.s3.vpc_endpoint_type
}

output "s3_endpoint_route_tables" {
  description = "Route tables the S3 endpoint is attached to."
  value       = tolist(data.aws_vpc_endpoint.s3.route_table_ids)
}
