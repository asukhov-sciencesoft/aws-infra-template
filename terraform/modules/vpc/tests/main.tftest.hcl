provider "aws" {
  region              = "eu-central-1"
  s3_use_path_style   = true
  allowed_account_ids = ["000000000000"]
}

variables {
  name = "tpl-dev"
}

run "apply" {
  command = apply

  assert {
    condition     = length(output.public_subnet_ids) == 3 && length(output.private_subnet_ids) == 3 && length(output.isolated_subnet_ids) == 3
    error_message = "Expected three public, three private and three isolated subnets."
  }

  assert {
    condition     = output.vpc_cidr == "10.20.0.0/16"
    error_message = "Default CIDR must be 10.20.0.0/16."
  }
}

run "readback" {
  command = apply

  module {
    source = "./tests/readback"
  }

  variables {
    vpc_id                   = run.apply.vpc_id
    isolated_route_table_ids = run.apply.isolated_route_table_ids
    private_route_table_ids  = run.apply.private_route_table_ids
    public_route_table_ids   = run.apply.public_route_table_ids
  }

  assert {
    condition     = output.isolated_tables_read == 1
    error_message = "The vpc module creates one shared isolated route table; it must have been read."
  }

  assert {
    condition     = length(output.private_routes) > 0
    error_message = "Positive control: private route tables must route to a NAT gateway."
  }

  assert {
    condition     = length(output.public_routes) > 0
    error_message = "Positive control: public route tables must route to an internet gateway."
  }

  assert {
    condition     = length(output.isolated_routes) == 0
    error_message = "Isolated route tables must have no gateway, NAT or other targets."
  }

  assert {
    condition     = output.s3_endpoint_type == "Gateway"
    error_message = "S3 endpoint must be a Gateway endpoint."
  }

  assert {
    condition     = length(output.s3_endpoint_route_tables) > 0 && toset(output.s3_endpoint_route_tables) == toset(run.apply.private_route_table_ids)
    error_message = "S3 endpoint must be attached to the private route tables."
  }
}

run "rejects_bad_cidr" {
  command = plan

  variables {
    cidr = "not-a-cidr"
  }

  expect_failures = [var.cidr]
}
