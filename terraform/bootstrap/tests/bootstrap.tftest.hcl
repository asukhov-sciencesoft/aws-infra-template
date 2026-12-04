provider "aws" {
  region              = "eu-central-1"
  s3_use_path_style   = true
  allowed_account_ids = ["000000000000"]
}

mock_provider "github" {
  override_data {
    target = data.github_user.owner
    values = { id = "111" }
  }
  override_data {
    target = data.github_repository.this
    values = { repo_id = 222 }
  }
}

# The emulator can't create aws_s3_bucket with AWS provider >= 6.23
# (https://github.com/aws/aws-emulator/issues/56); the bucket module has its own plan test.
override_module {
  target = module.state_bucket
  outputs = {
    id  = "aws-infra-template-tfstate-eu-central-1"
    arn = "arn:aws:s3:::aws-infra-template-tfstate-eu-central-1"
  }
}

variables {
  project        = "tpl"
  aws_account_id = "000000000000"
  github_owner   = "acme"
  github_repo    = "app"
}

run "bootstrap" {
  command = apply

  assert {
    condition     = module.github_oidc.subjects["ci-plan"] == "repo:acme@111/app@222:pull_request"
    error_message = "Trust policies must use GitHub's immutable sub format built from the owner and repo IDs."
  }

  assert {
    condition     = output.state_bucket == "aws-infra-template-tfstate-eu-central-1"
    error_message = "state_bucket must be the name parsed from backend.hcl."
  }

  assert {
    condition     = aws_secretsmanager_secret.flux_deploy_key.name == "tpl/flux-deploy-key" && aws_secretsmanager_secret.flux_deploy_key.recovery_window_in_days == 0
    error_message = "Deploy-key secret must be tpl/flux-deploy-key with recovery_window_in_days = 0."
  }

  assert {
    condition = (
      keys(jsondecode(aws_secretsmanager_secret_version.flux_deploy_key.secret_string)) == ["identity", "identity.pub"] &&
      startswith(jsondecode(aws_secretsmanager_secret_version.flux_deploy_key.secret_string).identity, "-----BEGIN OPENSSH PRIVATE KEY-----")
    )
    error_message = "Secret JSON must hold exactly identity (OpenSSH private key) and identity.pub."
  }

  assert {
    condition = (
      github_repository_deploy_key.flux.read_only &&
      github_repository_deploy_key.flux.title == "flux" &&
      github_repository_deploy_key.flux.repository == "app"
    )
    error_message = "Deploy key must be read-only, titled flux, on repo app."
  }

  assert {
    condition     = github_repository_deploy_key.flux.key == jsondecode(aws_secretsmanager_secret_version.flux_deploy_key.secret_string)["identity.pub"]
    error_message = "Deploy key must be the identity.pub stored in the secret."
  }

  assert {
    condition = (
      github_repository_ruleset.master.enforcement == "active" &&
      length(github_repository_ruleset.master.bypass_actors) == 0 &&
      contains(github_repository_ruleset.master.conditions[0].ref_name[0].include, "~DEFAULT_BRANCH") &&
      github_repository_ruleset.master.rules[0].deletion &&
      github_repository_ruleset.master.rules[0].non_fast_forward &&
      github_repository_ruleset.master.rules[0].pull_request[0].required_approving_review_count == 0
    )
    error_message = "Ruleset must be active, bypass-free, on the default branch, block deletion and force-push, and require a PR with 0 approvals."
  }

  assert {
    condition = (
      toset([for c in github_repository_ruleset.master.rules[0].required_status_checks[0].required_check : c.context]) == toset([for k, j in yamldecode(file("../../.github/workflows/checks.yml")).jobs : try(j.name, k)]) &&
      alltrue([for c in github_repository_ruleset.master.rules[0].required_status_checks[0].required_check : c.integration_id == 15368])
    )
    error_message = "Required checks must equal the checks.yml job names (key if unnamed), each from GitHub Actions (15368)."
  }

  assert {
    condition = (
      !github_repository_environment.dev.can_admins_bypass &&
      github_repository_environment.dev.deployment_branch_policy[0].custom_branch_policies &&
      !github_repository_environment.dev.deployment_branch_policy[0].protected_branches &&
      github_repository_environment_deployment_policy.dev_master.branch_pattern == "master"
    )
    error_message = "dev must allow only the master branch through a custom branch policy, with no admin bypass."
  }

  assert {
    condition     = keys(output.ci_role_arns) == ["ci-apply", "ci-ecr-push", "ci-plan"]
    error_message = "ci_role_arns must have exactly the three role keys."
  }
}

run "rejects_bad_account_id" {
  command = plan

  variables {
    aws_account_id = "123"
  }

  expect_failures = [var.aws_account_id]
}
