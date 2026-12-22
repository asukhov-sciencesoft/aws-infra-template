terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.74"
    }
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 3.6"
    }
    helm = {
      source  = "hashicorp/helm"
      version = "~> 3.3"
    }
  }

  # bucket and region come from backend.hcl
  backend "s3" {
    key          = "envs/dev/platform/terraform.tfstate"
    use_lockfile = true
    encrypt      = true
  }
}
