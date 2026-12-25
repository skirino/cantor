# Set these in the environment of the build tool and of every worker (docs/design/storage/cloudflare.md).

output "CANTOR_REMOTE_STORE" {
  description = "The endpoint with the bucket (path style)."
  value       = "https://${var.account_id}.r2.cloudflarestorage.com/${cloudflare_r2_bucket.cantor.name}"
}

output "CANTOR_S3_ACCESS_KEY" {
  value = cloudflare_account_token.r2_objects.id
}

output "CANTOR_S3_SECRET_KEY" {
  description = "SHA-256 of the token value. Sensitive: `terraform output -raw CANTOR_S3_SECRET_KEY`."
  value       = sha256(cloudflare_account_token.r2_objects.value)
  sensitive   = true
}

output "CANTOR_S3_REGION" {
  description = "R2 expects the region \"auto\" (the default of the client)."
  value       = "auto"
}
