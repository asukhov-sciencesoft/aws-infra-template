terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.74"
    }
  }

  # bucket and region come from backend.hcl
  backend "s3" {
    key          = "envs/dev/infra/terraform.tfstate"
    use_lockfile = true
    encrypt      = true
  }
}
