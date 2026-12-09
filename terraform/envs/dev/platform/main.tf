provider "aws" {
  region              = var.region
  allowed_account_ids = [var.aws_account_id]

  default_tags {
    tags = {
      project    = var.project
      env        = "dev"
      managed-by = "terraform"
      repo       = "${var.github_owner}/${var.github_repo}"
    }
  }
}

locals {
  backend_hcl = file("${path.module}/../../../bootstrap/backend.hcl")
  # Same anchored parse as bootstrap/main.tf.
  state_bucket = regex("(?m)^\\s*bucket\\s*=\\s*\"([^\"]+)\"", local.backend_hcl)[0]
  state_region = regex("(?m)^\\s*region\\s*=\\s*\"([^\"]+)\"", local.backend_hcl)[0]

  infra      = data.terraform_remote_state.infra.outputs
  deploy_key = jsondecode(data.aws_secretsmanager_secret_version.flux_deploy_key.secret_string)
}

data "terraform_remote_state" "infra" {
  backend = "s3"

  config = {
    bucket = local.state_bucket
    key    = "envs/dev/infra/terraform.tfstate"
    region = local.state_region
  }
}

data "aws_eks_cluster_auth" "this" {
  name = local.infra.cluster_name
}

data "aws_secretsmanager_secret_version" "flux_deploy_key" {
  secret_id = "${var.project}/flux-deploy-key"
}

provider "kubernetes" {
  host                   = local.infra.cluster_endpoint
  cluster_ca_certificate = base64decode(local.infra.cluster_certificate_authority_data)
  token                  = data.aws_eks_cluster_auth.this.token
}

provider "helm" {
  kubernetes = {
    host                   = local.infra.cluster_endpoint
    cluster_ca_certificate = base64decode(local.infra.cluster_certificate_authority_data)
    token                  = data.aws_eks_cluster_auth.this.token
  }
}

resource "kubernetes_manifest" "nodepool" {
  manifest = {
    apiVersion = "karpenter.sh/v1"
    kind       = "NodePool"
    metadata   = { name = "default" }
    spec = {
      template = {
        spec = {
          nodeClassRef = {
            group = "eks.amazonaws.com"
            kind  = "NodeClass"
            name  = "default"
          }
          requirements = [
            { key = "kubernetes.io/arch", operator = "In", values = ["amd64", "arm64"] },
            { key = "karpenter.sh/capacity-type", operator = "In", values = ["spot", "on-demand"] },
            { key = "eks.amazonaws.com/instance-category", operator = "In", values = ["t", "c", "m"] },
            { key = "eks.amazonaws.com/instance-size", operator = "In", values = ["medium", "large"] },
            # Drops t2.
            { key = "eks.amazonaws.com/instance-generation", operator = "Gt", values = ["2"] },
          ]
        }
      }
      limits = { cpu = local.infra.tier.nodepool_cpu_limit }
      disruption = {
        consolidationPolicy = "WhenEmptyOrUnderutilized"
        consolidateAfter    = "1m"
      }
    }
  }
}

module "flux" {
  source = "../../../modules/flux"

  # With general-purpose off, Flux's pods need this pool first.
  depends_on = [kubernetes_manifest.nodepool]

  git_url          = "ssh://git@github.com/${var.github_owner}/${var.github_repo}.git"
  branch           = var.flux_branch
  path             = "gitops/clusters/dev"
  ssh_identity     = local.deploy_key["identity"]
  ssh_identity_pub = local.deploy_key["identity.pub"]

  cluster_vars = {
    cluster_name     = local.infra.cluster_name
    region           = var.region
    vpc_id           = local.infra.vpc_id
    target_group_arn = local.infra.target_group_arn
    nlb_dns_name     = local.infra.nlb_dns_name
    alerts_topic_arn = local.infra.alerts_topic_arn
    ecr_frontend_url = local.infra.ecr_repository_urls["frontend"]
    ecr_backend_url  = local.infra.ecr_repository_urls["backend"]
  }
}
