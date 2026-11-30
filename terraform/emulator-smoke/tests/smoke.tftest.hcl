provider "aws" {
  region            = "eu-central-1"
  s3_use_path_style = true
  # no endpoints {} block: the provider must reach the emulator via AWS_ENDPOINT_URL alone
}

run "smoke" {
  command = apply

  assert {
    condition     = data.aws_caller_identity.current.account_id == "000000000000"
    error_message = "Not talking to the emulator (account is not 000000000000)."
  }

  assert {
    condition     = aws_vpc.this.id != ""
    error_message = "aws_vpc.this has no id."
  }

  assert {
    condition     = aws_subnet.a.id != ""
    error_message = "aws_subnet.a has no id."
  }

  assert {
    condition     = aws_subnet.b.id != ""
    error_message = "aws_subnet.b has no id."
  }

  assert {
    condition     = aws_security_group.this.id != ""
    error_message = "aws_security_group.this has no id."
  }

  assert {
    condition     = aws_iam_role.cluster.arn != ""
    error_message = "aws_iam_role.cluster has no arn."
  }

  assert {
    condition     = aws_iam_role.node.arn != ""
    error_message = "aws_iam_role.node has no arn."
  }

  # emulator gap at 1.0.888: provider reads bucket tags via S3 Control, whose account-ID host prefix can't reach the emulator (https://docs.aws.amazon.com/emulator/latest/userguide/point-sdk-to-emulator.html#point-sdk-host-names)
  # assert {
  #   condition     = aws_s3_bucket.this.arn != ""
  #   error_message = "aws_s3_bucket.this has no arn."
  # }

  assert {
    condition     = aws_ecr_repository.this.arn != ""
    error_message = "aws_ecr_repository.this has no arn."
  }

  assert {
    condition     = aws_sns_topic.this.arn != ""
    error_message = "aws_sns_topic.this has no arn."
  }

  assert {
    condition     = aws_secretsmanager_secret.this.arn != ""
    error_message = "aws_secretsmanager_secret.this has no arn."
  }

  assert {
    condition     = aws_secretsmanager_secret_version.this.version_id != ""
    error_message = "aws_secretsmanager_secret_version.this has no version_id."
  }

  assert {
    condition     = aws_cloudwatch_metric_alarm.this.arn != ""
    error_message = "aws_cloudwatch_metric_alarm.this has no arn."
  }

  assert {
    condition     = aws_cloudwatch_log_group.this.arn != ""
    error_message = "aws_cloudwatch_log_group.this has no arn."
  }

  assert {
    condition     = aws_db_subnet_group.this.arn != ""
    error_message = "aws_db_subnet_group.this has no arn."
  }

  assert {
    condition     = aws_elasticache_subnet_group.this.arn != ""
    error_message = "aws_elasticache_subnet_group.this has no arn."
  }

  assert {
    condition     = aws_lb.this.arn != ""
    error_message = "aws_lb.this has no arn."
  }

  assert {
    condition     = aws_lb_target_group.this.arn != ""
    error_message = "aws_lb_target_group.this has no arn."
  }

  assert {
    condition     = aws_eks_cluster.this.arn != ""
    error_message = "aws_eks_cluster.this has no arn."
  }

  assert {
    condition     = aws_budgets_budget.this.id != ""
    error_message = "aws_budgets_budget.this has no id."
  }

  assert {
    condition     = strcontains(aws_vpc.this.arn, ":eu-central-1:")
    error_message = "aws_vpc.this ARN is not in eu-central-1."
  }

  assert {
    condition     = strcontains(aws_ecr_repository.this.arn, ":eu-central-1:")
    error_message = "aws_ecr_repository.this ARN is not in eu-central-1."
  }

  assert {
    condition     = strcontains(aws_sns_topic.this.arn, ":eu-central-1:")
    error_message = "aws_sns_topic.this ARN is not in eu-central-1."
  }

  assert {
    condition     = strcontains(aws_secretsmanager_secret.this.arn, ":eu-central-1:")
    error_message = "aws_secretsmanager_secret.this ARN is not in eu-central-1."
  }

  assert {
    condition     = strcontains(aws_cloudwatch_metric_alarm.this.arn, ":eu-central-1:")
    error_message = "aws_cloudwatch_metric_alarm.this ARN is not in eu-central-1."
  }

  assert {
    condition     = strcontains(aws_cloudwatch_log_group.this.arn, ":eu-central-1:")
    error_message = "aws_cloudwatch_log_group.this ARN is not in eu-central-1."
  }

  assert {
    condition     = strcontains(aws_db_subnet_group.this.arn, ":eu-central-1:")
    error_message = "aws_db_subnet_group.this ARN is not in eu-central-1."
  }

  assert {
    condition     = strcontains(aws_elasticache_subnet_group.this.arn, ":eu-central-1:")
    error_message = "aws_elasticache_subnet_group.this ARN is not in eu-central-1."
  }

  assert {
    condition     = strcontains(aws_lb.this.arn, ":eu-central-1:")
    error_message = "aws_lb.this ARN is not in eu-central-1."
  }

  assert {
    condition     = strcontains(aws_lb_target_group.this.arn, ":eu-central-1:")
    error_message = "aws_lb_target_group.this ARN is not in eu-central-1."
  }

  assert {
    condition     = strcontains(aws_eks_cluster.this.arn, ":eu-central-1:")
    error_message = "aws_eks_cluster.this ARN is not in eu-central-1."
  }
}
