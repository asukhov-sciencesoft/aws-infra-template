provider "aws" {
  region              = "eu-central-1"
  s3_use_path_style   = true
  allowed_account_ids = ["000000000000"]
}

variables {
  project               = "tpl"
  subject_prefix        = "repo:acme@111/app@222"
  state_bucket_arn      = "arn:aws:s3:::tpl-tfstate"
  deploy_key_secret_arn = "arn:aws:secretsmanager:eu-central-1:000000000000:secret:tpl/flux-deploy-key-AbCdEf"
}

run "trust" {
  command = apply

  assert {
    condition = alltrue([
      for k, sub in {
        "ci-plan"     = "repo:acme@111/app@222:pull_request"
        "ci-apply"    = "repo:acme@111/app@222:environment:dev"
        "ci-ecr-push" = "repo:acme@111/app@222:ref:refs/heads/master"
      } : jsondecode(aws_iam_role.this[k].assume_role_policy).Statement[0].Condition.StringEquals["token.actions.githubusercontent.com:sub"] == sub
    ])
    error_message = "Each role must trust exactly its own sub claim."
  }

  assert {
    condition     = alltrue([for r in aws_iam_role.this : length(jsondecode(r.assume_role_policy).Statement) == 1])
    error_message = "Every trust policy must have exactly one statement (the asserts below inspect only Statement[0])."
  }

  assert {
    condition = alltrue([
      for r in aws_iam_role.this :
      jsondecode(r.assume_role_policy).Statement[0].Condition.StringEquals["token.actions.githubusercontent.com:aud"] == "sts.amazonaws.com"
    ])
    error_message = "Every role must require aud sts.amazonaws.com."
  }

  assert {
    condition = alltrue([
      for r in aws_iam_role.this :
      !can(jsondecode(r.assume_role_policy).Statement[0].Condition.StringLike) && !strcontains(r.assume_role_policy, "*")
    ])
    error_message = "Trust policies must not use StringLike or wildcards."
  }

  assert {
    condition     = keys(output.role_arns) == ["ci-apply", "ci-ecr-push", "ci-plan"]
    error_message = "role_arns must have exactly the three role keys."
  }
}

run "permissions" {
  command = apply

  assert {
    condition = (
      aws_iam_role_policy_attachment.managed["ci-plan"].policy_arn == "arn:aws:iam::aws:policy/ReadOnlyAccess" &&
      aws_iam_role_policy_attachment.managed["ci-apply"].policy_arn == "arn:aws:iam::aws:policy/AdministratorAccess" &&
      !contains(keys(aws_iam_role_policy_attachment.managed), "ci-ecr-push")
    )
    error_message = "Managed policies: ReadOnly on plan, Administrator on apply, none on ecr-push."
  }

  assert {
    condition = (
      [for s in jsondecode(aws_iam_role_policy.ci_plan.policy).Statement : s.Resource if contains(s.Action, "s3:PutObject")] == [["arn:aws:s3:::tpl-tfstate/*.tflock"]] &&
      [for s in jsondecode(aws_iam_role_policy.ci_plan.policy).Statement : s.Resource if contains(s.Action, "s3:DeleteObject")] == [["arn:aws:s3:::tpl-tfstate/*.tflock"]] &&
      [for s in jsondecode(aws_iam_role_policy.ci_plan.policy).Statement : s.Resource if contains(s.Action, "secretsmanager:GetSecretValue")] == [["arn:aws:secretsmanager:eu-central-1:000000000000:secret:tpl/flux-deploy-key-AbCdEf"]]
    )
    error_message = "ci-plan write and secret access must be scoped to the lock files and the deploy key."
  }

  assert {
    condition = [
      for s in jsondecode(aws_iam_role_policy.ci_ecr_push.policy).Statement : s.Resource if contains(s.Action, "ecr:PutImage")
    ] == [["arn:aws:ecr:eu-central-1:000000000000:repository/tpl-*"]]
    error_message = "ci-ecr-push must be scoped to tpl-* repositories."
  }
}

run "rejects_mutable_prefix" {
  command = plan

  variables {
    subject_prefix = "repo:acme/app"
  }

  expect_failures = [var.subject_prefix]
}
