variable "name" {
  description = "Repository name."
  type        = string
}

data "aws_ecr_repository" "this" {
  name = var.name
}

output "image_tag_mutability" {
  description = "Tag mutability as read back."
  value       = data.aws_ecr_repository.this.image_tag_mutability
}

output "scan_on_push" {
  description = "Scan-on-push as read back."
  value       = data.aws_ecr_repository.this.image_scanning_configuration[0].scan_on_push
}
