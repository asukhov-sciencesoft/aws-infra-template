terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.74"
    }
    # external: the aws provider has no plural access-entry data source, so the readback lists them with the aws CLI
    external = {
      source  = "hashicorp/external"
      version = "~> 2.3"
    }
  }
}
