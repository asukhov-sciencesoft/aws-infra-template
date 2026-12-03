data "aws_caller_identity" "current" {}
data "aws_region" "current" {}

locals {
  repo = "${var.github_owner}/${var.github_repo}"

  # Exact sub claims, no wildcards: each role is reachable from one workflow context only.
  subs = {
    "ci-plan"     = "repo:${local.repo}:pull_request"
    "ci-apply"    = "repo:${local.repo}:environment:dev"
    "ci-ecr-push" = "repo:${local.repo}:ref:refs/heads/master"
  }

  managed_policies = {
    "ci-plan"  = "arn:aws:iam::aws:policy/ReadOnlyAccess"
    "ci-apply" = "arn:aws:iam::aws:policy/AdministratorAccess"
  }

  ecr_repos = "arn:aws:ecr:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:repository/${var.project}-*"
}

resource "aws_iam_openid_connect_provider" "github" {
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
}

resource "aws_iam_role" "this" {
  for_each = local.subs

  name = "${var.project}-${each.key}"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRoleWithWebIdentity"
      Principal = { Federated = aws_iam_openid_connect_provider.github.arn }
      Condition = {
        StringEquals = {
          "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com"
          "token.actions.githubusercontent.com:sub" = each.value
        }
      }
    }]
  })
}

# ci-apply is deliberately admin: it creates IAM, EKS and VPC resources, and is gated by the dev environment.
resource "aws_iam_role_policy_attachment" "managed" {
  for_each = local.managed_policies

  role       = aws_iam_role.this[each.key].name
  policy_arn = each.value
}

resource "aws_iam_role_policy" "ci_plan" {
  name = "state-lock-and-deploy-key"
  role = aws_iam_role.this["ci-plan"].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["s3:ListBucket"]
        Resource = [var.state_bucket_arn]
      },
      {
        Effect   = "Allow"
        Action   = ["s3:GetObject"]
        Resource = ["${var.state_bucket_arn}/*"]
      },
      {
        Effect   = "Allow"
        Action   = ["s3:PutObject", "s3:DeleteObject"]
        Resource = ["${var.state_bucket_arn}/*.tflock"]
      },
      {
        Effect   = "Allow"
        Action   = ["secretsmanager:GetSecretValue"]
        Resource = [var.deploy_key_secret_arn]
      },
    ]
  })
}

resource "aws_iam_role_policy" "ci_ecr_push" {
  name = "ecr-push"
  role = aws_iam_role.this["ci-ecr-push"].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["ecr:GetAuthorizationToken"]
        Resource = ["*"] # the API does not support resource-level scoping
      },
      {
        Effect = "Allow"
        Action = [
          "ecr:BatchCheckLayerAvailability",
          "ecr:BatchGetImage",
          "ecr:GetDownloadUrlForLayer",
          "ecr:InitiateLayerUpload",
          "ecr:UploadLayerPart",
          "ecr:CompleteLayerUpload",
          "ecr:PutImage",
        ]
        Resource = [local.ecr_repos]
      },
    ]
  })
}
