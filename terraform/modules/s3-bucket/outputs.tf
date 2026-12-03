output "id" {
  description = "Bucket name."
  value       = module.this.s3_bucket_id
}

output "arn" {
  description = "Bucket ARN."
  value       = module.this.s3_bucket_arn
}
