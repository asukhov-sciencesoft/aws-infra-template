provider "aws" {
  region              = var.region
  allowed_account_ids = [var.aws_account_id]

  default_tags {
    tags = {
      project    = var.project
      env        = "bootstrap"
      managed-by = "terraform"
      repo       = "${var.github_owner}/${var.github_repo}"
    }
  }
}

provider "github" {
  owner = var.github_owner
}

locals {
  # One source for the name, so the backend and the bucket can't drift.
  # Anchored to a line start, so a commented-out `# bucket = ...` can't match.
  state_bucket_name = regex("(?m)^\\s*bucket\\s*=\\s*\"([^\"]+)\"", file("${path.module}/backend.hcl"))[0]
}

module "state_bucket" {
  source = "../modules/s3-bucket"

  name          = local.state_bucket_name
  force_destroy = var.state_bucket_force_destroy
}

# GitHub issues OIDC sub claims in the immutable format (owner and repo IDs included),
# so a renamed or re-created repo with the same name can't match.
data "github_user" "owner" {
  username = var.github_owner
}

data "github_repository" "this" {
  name = var.github_repo
}

module "github_oidc" {
  source = "../modules/github-oidc"

  project               = var.project
  subject_prefix        = "repo:${var.github_owner}@${data.github_user.owner.id}/${var.github_repo}@${data.github_repository.this.repo_id}"
  state_bucket_arn      = module.state_bucket.arn
  deploy_key_secret_arn = aws_secretsmanager_secret.flux_deploy_key.arn
}

# Flux deploy key: the private half lives only in Secrets Manager, the public half on the repo.
resource "tls_private_key" "flux" {
  algorithm = "ED25519"
}

# recovery_window_in_days = 0: teardown and re-bootstrap must not collide with a secret pending deletion.
resource "aws_secretsmanager_secret" "flux_deploy_key" {
  name                    = "${var.project}/flux-deploy-key"
  recovery_window_in_days = 0
}

resource "aws_secretsmanager_secret_version" "flux_deploy_key" {
  secret_id = aws_secretsmanager_secret.flux_deploy_key.id
  secret_string = jsonencode({
    identity       = tls_private_key.flux.private_key_openssh
    "identity.pub" = tls_private_key.flux.public_key_openssh
  })
}

resource "github_repository_deploy_key" "flux" {
  repository = var.github_repo
  title      = "flux"
  key        = tls_private_key.flux.public_key_openssh
  read_only  = true
}

# Only master may deploy to dev, which is what makes ci-apply's environment:dev trust safe.
# No admin bypass: the branch policy is the only thing keeping ci-apply away from PR code.
resource "github_repository_environment" "dev" {
  repository        = var.github_repo
  environment       = "dev"
  can_admins_bypass = false

  deployment_branch_policy {
    protected_branches     = false
    custom_branch_policies = true
  }
}

resource "github_repository_environment_deployment_policy" "dev_master" {
  repository     = var.github_repo
  environment    = github_repository_environment.dev.environment
  branch_pattern = "master"
}

resource "github_repository_ruleset" "master" {
  name        = "master"
  repository  = var.github_repo
  target      = "branch"
  enforcement = "active"

  conditions {
    ref_name {
      include = ["~DEFAULT_BRANCH"]
      exclude = []
    }
  }

  rules {
    deletion         = true
    non_fast_forward = true

    # 0 approvals: one maintainer merges their own PRs.
    pull_request {
      required_approving_review_count = 0
    }

    required_status_checks {
      strict_required_status_checks_policy = false

      dynamic "required_check" {
        for_each = ["secrets", "lint", "emulator-test"]
        content {
          context        = required_check.value
          integration_id = 15368 # GitHub Actions
        }
      }
    }
  }
}
