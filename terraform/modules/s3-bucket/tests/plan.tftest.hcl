# Plan-only: the emulator can't create aws_s3_bucket with AWS provider >= 6.23
# (https://github.com/aws/aws-emulator/issues/56). Switch to `command = apply` when it's fixed.
provider "aws" {
  region              = "eu-central-1"
  s3_use_path_style   = true
  allowed_account_ids = ["000000000000"]
}

# override_during = plan, otherwise the bucket policy stays unknown at plan.
override_resource {
  target          = module.this.aws_s3_bucket.this[0]
  override_during = plan
  values = {
    id     = "tpl-tfstate"
    arn    = "arn:aws:s3:::tpl-tfstate"
    bucket = "tpl-tfstate"
  }
}

variables {
  name = "tpl-tfstate"
}

run "defaults" {
  command = plan

  assert {
    condition     = module.this.aws_s3_bucket_versioning_status == "Enabled"
    error_message = "Versioning must be Enabled."
  }

  assert {
    condition     = strcontains(module.this.s3_bucket_policy, "aws:SecureTransport")
    error_message = "Bucket policy must deny non-TLS requests."
  }

  assert {
    condition     = output.arn == "arn:aws:s3:::tpl-tfstate" && output.id == "tpl-tfstate"
    error_message = "Unexpected id/arn outputs."
  }
}
