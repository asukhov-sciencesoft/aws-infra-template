output "state_bucket" {
  description = "Terraform state bucket name."
  value       = local.state_bucket_name
}

output "ci_role_arns" {
  description = "CI role ARNs keyed by ci-plan, ci-apply and ci-ecr-push."
  value       = module.github_oidc.role_arns
}

output "deploy_key_secret_arn" {
  description = "ARN of the Secrets Manager secret holding the Flux deploy key."
  value       = aws_secretsmanager_secret.flux_deploy_key.arn
}
