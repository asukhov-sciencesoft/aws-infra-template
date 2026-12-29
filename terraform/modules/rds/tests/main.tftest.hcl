provider "aws" {
  region              = "eu-central-1"
  s3_use_path_style   = true
  allowed_account_ids = ["000000000000"]
}

variables {
  name                = "tpl-dev"
  instance_class      = "db.t4g.micro"
  multi_az            = false
  deletion_protection = false
  skip_final_snapshot = true
}

run "network" {
  command = apply

  module {
    source = "../vpc"
  }
}

run "client" {
  command = apply

  module {
    source = "./tests/fixture"
  }

  variables {
    vpc_id = run.network.vpc_id
  }
}

run "apply" {
  command = apply

  variables {
    vpc_id                    = run.network.vpc_id
    subnet_ids                = slice(run.network.isolated_subnet_ids, 0, 2)
    allowed_security_group_id = run.client.security_group_id
  }

  assert {
    condition     = output.master_secret_arn != ""
    error_message = "The managed master secret ARN must be set."
  }

  assert {
    condition     = output.address != "" && output.resource_id != "" && output.security_group_id != ""
    error_message = "address, resource_id and security_group_id must be set."
  }

  # The aws_db_instance data source cannot read these back, and test assertions cannot reach nested module resources.
  assert {
    condition     = output.iam_database_authentication_enabled && output.auto_minor_version_upgrade && output.manage_master_user_password
    error_message = "IAM database authentication, automatic minor upgrades and the managed master password must be on."
  }

  assert {
    condition     = output.db_name == "app"
    error_message = "Initial database must be app."
  }
}

run "readback" {
  command = apply

  module {
    source = "./tests/readback"
  }

  variables {
    name              = "tpl-dev"
    security_group_id = run.apply.security_group_id
  }

  assert {
    condition     = output.instance.engine == "postgres" && startswith(output.instance.engine_version, "18")
    error_message = "Engine must be postgres 18."
  }

  assert {
    condition     = output.instance.storage_encrypted && !output.instance.publicly_accessible
    error_message = "Storage must be encrypted and the instance not public."
  }

  assert {
    condition     = output.instance.backup_retention_period == 7
    error_message = "Backups must be kept 7 days."
  }

  assert {
    condition     = output.instance.multi_az == false
    error_message = "multi_az must pass through."
  }

  assert {
    condition     = toset(output.subnet_ids) == toset(slice(run.network.isolated_subnet_ids, 0, 2))
    error_message = "The DB subnet group must hold exactly the given subnets."
  }

  assert {
    condition = length(output.ingress_rules) == 1 && alltrue([
      for r in output.ingress_rules :
      r.ip_protocol == "tcp" && r.from_port == 5432 && r.to_port == 5432 && r.referenced_security_group_id == run.client.security_group_id
    ])
    error_message = "The only ingress rule must be TCP 5432 from the allowed security group."
  }
}

run "switches_passed" {
  command = plan

  variables {
    vpc_id                    = run.network.vpc_id
    subnet_ids                = slice(run.network.isolated_subnet_ids, 0, 2)
    allowed_security_group_id = run.client.security_group_id
    multi_az                  = true
    deletion_protection       = true
    skip_final_snapshot       = false
  }

  assert {
    condition     = output.multi_az == true && output.deletion_protection == true && output.skip_final_snapshot == false
    error_message = "multi_az, deletion_protection and skip_final_snapshot must be passed through."
  }
}
