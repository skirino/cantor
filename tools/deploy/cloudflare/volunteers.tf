# Developer machines as workers (docs/design/execution/volunteer-workers.md): each owner has a broker token
# and storage credentials of their own. Revoke an owner by removing the name and applying.

variable "volunteers" {
  description = "Names of the owners of machines that may serve as volunteer workers."
  type        = set(string)
  default     = []

  validation {
    # a name is part of object keys and of the token list of the broker
    condition     = alltrue([for name in var.volunteers : can(regex("^[A-Za-z0-9._-]+$", name))])
    error_message = "A volunteer's name may contain only letters, digits, '.', '_' and '-'."
  }
}

resource "random_password" "volunteer_broker_token" {
  for_each = var.volunteers
  length   = 48
  special  = false
}

# The permissions of a worker (main.tf): read and write of the data bucket, read of the control bucket.
resource "cloudflare_account_token" "r2_volunteer" {
  for_each   = var.volunteers
  account_id = var.account_id
  name       = "${var.name_prefix}-volunteer-${each.key}"
  policies   = local.worker_policies
}

output "volunteers" {
  description = "What each owner needs, by name: `terraform output -json volunteers`."
  value = {
    for name in var.volunteers : name => {
      CANTOR_WORKER_TOKEN  = random_password.volunteer_broker_token[name].result
      CANTOR_S3_ACCESS_KEY = cloudflare_account_token.r2_volunteer[name].id
      CANTOR_S3_SECRET_KEY = sha256(cloudflare_account_token.r2_volunteer[name].value)
    }
  }
  sensitive = true
}
