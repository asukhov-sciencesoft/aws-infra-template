variable "isolated_route_table_ids" {
  description = "Route tables of the isolated subnets."
  type        = list(string)
}

variable "vpc_id" {
  description = "VPC to look the S3 endpoint up in."
  type        = string
}

variable "private_route_table_ids" {
  description = "Route tables of the private subnets (positive control)."
  type        = list(string)
}

data "aws_route_table" "isolated" {
  for_each       = toset(var.isolated_route_table_ids)
  route_table_id = each.value
}

data "aws_route_table" "private" {
  for_each       = toset(var.private_route_table_ids)
  route_table_id = each.value
}

data "aws_vpc_endpoint" "s3" {
  vpc_id       = var.vpc_id
  service_name = "com.amazonaws.eu-central-1.s3"
}

locals {
  # "local" is the implicit in-VPC route every table has; it is not a gateway or NAT target
  isolated_routes = flatten([
    for rt in data.aws_route_table.isolated : [
      for r in rt.routes : [
        for t in [r.gateway_id, r.nat_gateway_id, r.transit_gateway_id, r.vpc_peering_connection_id, r.network_interface_id] : t if t != "" && t != "local"
      ]
    ]
  ])
  private_nat_routes = flatten([
    for rt in data.aws_route_table.private : [
      for r in rt.routes : r.nat_gateway_id if r.nat_gateway_id != ""
    ]
  ])
}

output "isolated_tables_read" {
  description = "Number of isolated route tables actually read."
  value       = length(data.aws_route_table.isolated)
}

output "isolated_routes" {
  description = "Every gateway/NAT/other route target in the isolated route tables, excluding local."
  value       = local.isolated_routes
}

output "private_nat_routes" {
  description = "NAT gateway targets in the private route tables (positive control)."
  value       = local.private_nat_routes
}

output "s3_endpoint_type" {
  description = "Type of the S3 endpoint as read back."
  value       = data.aws_vpc_endpoint.s3.vpc_endpoint_type
}

output "s3_endpoint_route_tables" {
  description = "Route tables the S3 endpoint is attached to."
  value       = tolist(data.aws_vpc_endpoint.s3.route_table_ids)
}
