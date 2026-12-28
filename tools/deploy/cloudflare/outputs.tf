# Set these in the environment of the build tool and of every worker (docs/design/storage/cloudflare.md).

output "CANTOR_REMOTE_STORE" {
  description = "The endpoint with the data bucket (path style)."
  value       = "https://${var.account_id}.r2.cloudflarestorage.com/${cloudflare_r2_bucket.data.name}"
}

output "CANTOR_REMOTE_CONTROL_STORE" {
  description = "The endpoint with the control bucket."
  value       = "https://${var.account_id}.r2.cloudflarestorage.com/${cloudflare_r2_bucket.control.name}"
}

output "CANTOR_S3_ACCESS_KEY" {
  description = "For the build tool."
  value       = cloudflare_account_token.r2_build.id
}

output "CANTOR_S3_SECRET_KEY" {
  description = "For the build tool: `terraform output -raw CANTOR_S3_SECRET_KEY`."
  value       = sha256(cloudflare_account_token.r2_build.value)
  sensitive   = true
}

output "CANTOR_WORKER_S3_ACCESS_KEY" {
  description = "For the workers, as their CANTOR_S3_ACCESS_KEY."
  value       = cloudflare_account_token.r2_worker.id
}

output "CANTOR_WORKER_S3_SECRET_KEY" {
  description = "For the workers, as their CANTOR_S3_SECRET_KEY."
  value       = sha256(cloudflare_account_token.r2_worker.value)
  sensitive   = true
}

output "CANTOR_S3_REGION" {
  description = "R2 expects the region \"auto\" (the default of the client)."
  value       = "auto"
}

output "CANTOR_BROKER" {
  description = "The --broker endpoint; null unless workers_subdomain is set."
  value       = var.workers_subdomain == null ? null : "wss://${var.broker_name}.${trimsuffix(var.workers_subdomain, ".workers.dev")}.workers.dev"
}

output "CANTOR_BROKER_TOKEN" {
  description = "For the build tool: `terraform output -raw CANTOR_BROKER_TOKEN`."
  value       = random_password.broker_client_token.result
  sensitive   = true
}

output "CANTOR_WORKER_TOKEN" {
  description = "For the workers: `terraform output -raw CANTOR_WORKER_TOKEN`."
  value       = random_password.broker_worker_token.result
  sensitive   = true
}

output "CANTOR_BROKER_OBSERVER_TOKEN" {
  description = "For reading the demand observations: `cantor-broker observe wss://<host> 443`."
  value       = random_password.broker_observer_token.result
  sensitive   = true
}

output "CANTOR_REMOTE_REFRESH_DAYS" {
  description = "A used object older than this is rewritten, well before the bucket would delete it."
  value       = floor(var.remote_cache_days / 2)
}
