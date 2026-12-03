output "role_arns" {
  description = "Role ARNs keyed by ci-plan, ci-apply and ci-ecr-push."
  value       = { for k, r in aws_iam_role.this : k => r.arn }
}

output "oidc_provider_arn" {
  description = "GitHub OIDC provider ARN."
  value       = aws_iam_openid_connect_provider.github.arn
}

output "subjects" {
  description = "OIDC sub claim each role trusts, keyed by role."
  value       = local.subs
}
