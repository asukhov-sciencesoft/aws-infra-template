variable "isolated_route_table_ids" {
  description = "Route tables of the isolated subnets."
  type        = list(string)
}

variable "vpc_id" {
  description = "VPC to look the S3 endpoint up in."
  type        = string
}

data "aws_route_table" "isolated" {
  for_each       = toset(var.isolated_route_table_ids)
  route_table_id = each.value
}

data "aws_vpc_endpoint" "s3" {
  vpc_id       = var.vpc_id
  service_name = "com.amazonaws.eu-central-1.s3"
}

output "isolated_routes" {
  description = "Every non-empty route target in the isolated route tables."
  value = flatten([
    for rt in data.aws_route_table.isolated : [
      for r in rt.routes : compact([
        r.gateway_id, r.nat_gateway_id, r.transit_gateway_id,
        r.vpc_peering_connection_id, r.network_interface_id,
      ])
    ]
  ])
}

output "s3_endpoint_type" {
  description = "Type of the S3 endpoint as read back."
  value       = data.aws_vpc_endpoint.s3.vpc_endpoint_type
}

output "s3_endpoint_route_tables" {
  description = "Route tables the S3 endpoint is attached to."
  value       = tolist(data.aws_vpc_endpoint.s3.route_table_ids)
}
