provider "cloudflare" {
  # The credential comes from the environment: CLOUDFLARE_API_TOKEN, an account API token that may create R2
  # buckets, account API tokens and Workers scripts (see README.md). It is not written in any file.
}

variable "account_id" {
  description = "The Cloudflare account id (dashboard, right side of the account home)."
  type        = string
}

variable "bucket_name" {
  description = "Name of the R2 bucket that holds cas/ and action-cache/."
  type        = string
  default     = "cantor-test"
}

variable "bucket_location" {
  description = "Location hint of the bucket (wnam, enam, weur, eeur, apac, oc); null lets Cloudflare choose."
  type        = string
  default     = null
}

# The bucket. force_destroy makes `terraform destroy` remove it even when it holds objects: this is a
# test/cache bucket, everything in it can be rebuilt.
resource "cloudflare_r2_bucket" "cantor" {
  account_id    = var.account_id
  name          = var.bucket_name
  location      = var.bucket_location
  force_destroy = true
}

# Filtered here and not by the data source's `name`, which wants a URL-encoded value.
data "cloudflare_account_api_token_permission_groups_list" "all" {
  account_id = var.account_id
}

# The credential of the build tool and the workers: read and write of the objects of this one bucket.
# R2's S3 API credentials are derived from an API token (the token's id is the access key id and the SHA-256
# of its value is the secret access key), so no separate S3 key resource exists.
# The token is owned by the account, not by a user: creating user tokens needs a Terraform token that can
# create tokens with access to anything its user has.
resource "cloudflare_account_token" "r2_objects" {
  account_id = var.account_id
  name       = "cantor-${var.bucket_name}-objects"
  policies = [{
    effect = "allow"
    permission_groups = [{
      id = one([
        for group in data.cloudflare_account_api_token_permission_groups_list.all.result : group.id
        if group.name == "Workers R2 Storage Bucket Item Write"
      ])
    }]
    resources = jsonencode({
      "com.cloudflare.edge.r2.bucket.${var.account_id}_default_${cloudflare_r2_bucket.cantor.name}" = "*"
    })
  }]
}

# The cache does not grow without bound: objects are deleted a number of days after they were written.
# R2 knows nothing of reads, so the client rewrites an old object that it uses (CANTOR_REMOTE_REFRESH_DAYS).
variable "remote_cache_days" {
  description = "Days after which an object of the remote store is deleted, unless a build rewrote it."
  type        = number
  default     = 30

  validation {
    condition     = var.remote_cache_days >= 4 && floor(var.remote_cache_days) == var.remote_cache_days
    error_message = "remote_cache_days must be a whole number of at least 4."
  }
}

# unison-objects/ is not listed: some of its objects are not looked at again while others still need them.
resource "cloudflare_r2_bucket_lifecycle" "cantor" {
  account_id  = var.account_id
  bucket_name = cloudflare_r2_bucket.cantor.name
  rules = [for prefix in ["cas/", "action-cache/", "packs/", "pack-indexes/", "pack-chunks/"] : {
    id         = "expire-${trimsuffix(prefix, "/")}"
    enabled    = true
    conditions = { prefix = prefix }
    delete_objects_transition = {
      condition = { type = "Age", max_age = var.remote_cache_days * 86400 }
    }
  }]
}
