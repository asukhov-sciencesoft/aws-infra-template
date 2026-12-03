module "this" {
  source  = "terraform-aws-modules/s3-bucket/aws"
  version = "5.18.0"

  bucket        = var.name
  force_destroy = var.force_destroy

  versioning                            = { enabled = true }
  attach_deny_insecure_transport_policy = true

  server_side_encryption_configuration = {
    rule = {
      apply_server_side_encryption_by_default = {
        sse_algorithm = "AES256"
      }
    }
  }
}
