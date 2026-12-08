output "repository_url" {
  description = "Repository URL."
  value       = module.this.repository_url
}

output "repository_arn" {
  description = "Repository ARN."
  value       = module.this.repository_arn
}

output "repository_name" {
  description = "Repository name."
  value       = var.name
}

output "force_delete" {
  description = "Whether the repository is deleted with images still in it."
  value       = var.force_delete
}

output "lifecycle_policy" {
  description = "Lifecycle policy JSON passed to the repository (the provider has no data source to read it back)."
  value       = local.lifecycle_policy
}
