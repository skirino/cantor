provider "cloudflare" {
  # The credential comes from the environment: CLOUDFLARE_API_TOKEN, an account API token that may create R2
  # buckets, account API tokens and Workers scripts (see README.md). It is not written in any file.
}

variable "account_id" {
  description = "The Cloudflare account id (dashboard, right side of the account home)."
  type        = string
}

variable "name_prefix" {
  description = "Prefix of the names of the two R2 buckets (<prefix>-data, <prefix>-control) and of their tokens."
  type        = string
  default     = "cantor-test"
}

variable "bucket_location" {
  description = "Location hint of the bucket (wnam, enam, weur, eeur, apac, oc); null lets Cloudflare choose."
  type        = string
  default     = null
}

# Two buckets, because R2 grants permissions by bucket. "data" holds what workers write (cas/ and the tree
# packs). "control" holds action-cache/ and unison-objects/, which only the build tool writes.
# force_destroy makes `terraform destroy` remove a bucket even when it holds objects: these are test/cache
# buckets, everything in them can be rebuilt.
resource "cloudflare_r2_bucket" "data" {
  account_id    = var.account_id
  name          = "${var.name_prefix}-data"
  location      = var.bucket_location
  force_destroy = true
}

resource "cloudflare_r2_bucket" "control" {
  account_id    = var.account_id
  name          = "${var.name_prefix}-control"
  location      = var.bucket_location
  force_destroy = true
}

# Filtered here and not by the data source's `name`, which wants a URL-encoded value.
data "cloudflare_account_api_token_permission_groups_list" "all" {
  account_id = var.account_id
}

locals {
  permission_group_ids = {
    for name in ["Read", "Write"] : name => one([
      for group in data.cloudflare_account_api_token_permission_groups_list.all.result : group.id
      if group.name == "Workers R2 Storage Bucket Item ${name}"
    ])
  }
  bucket_resources = {
    data    = "com.cloudflare.edge.r2.bucket.${var.account_id}_default_${cloudflare_r2_bucket.data.name}"
    control = "com.cloudflare.edge.r2.bucket.${var.account_id}_default_${cloudflare_r2_bucket.control.name}"
  }
}

# R2's S3 API credentials are derived from an API token (the token's id is the access key id and the SHA-256
# of its value is the secret access key), so no separate S3 key resource exists.
# The tokens are owned by the account, not by a user: creating user tokens needs a Terraform token that can
# create tokens with access to anything its user has.

# The build tool: read and write of the objects of both buckets.
resource "cloudflare_account_token" "r2_build" {
  account_id = var.account_id
  name       = "${var.name_prefix}-build"
  policies = [{
    effect            = "allow"
    permission_groups = [{ id = local.permission_group_ids["Write"] }]
    resources = jsonencode({
      (local.bucket_resources.data)    = "*"
      (local.bucket_resources.control) = "*"
    })
  }]
}

# Workers: read and write of the data bucket, read of the control bucket.
resource "cloudflare_account_token" "r2_worker" {
  account_id = var.account_id
  name       = "${var.name_prefix}-worker"
  policies = [
    {
      effect            = "allow"
      permission_groups = [{ id = local.permission_group_ids["Write"] }]
      resources         = jsonencode({ (local.bucket_resources.data) = "*" })
    },
    {
      effect            = "allow"
      permission_groups = [{ id = local.permission_group_ids["Read"] }]
      resources         = jsonencode({ (local.bucket_resources.control) = "*" })
    },
  ]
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
# unison-objects/ is kept.
resource "cloudflare_r2_bucket_lifecycle" "cantor" {
  for_each = {
    (cloudflare_r2_bucket.data.name)    = ["cas/", "packs/", "pack-indexes/", "pack-chunks/"]
    (cloudflare_r2_bucket.control.name) = ["action-cache/"]
  }
  account_id  = var.account_id
  bucket_name = each.key
  rules = [for prefix in each.value : {
    id         = "expire-${trimsuffix(prefix, "/")}"
    enabled    = true
    conditions = { prefix = prefix }
    delete_objects_transition = {
      condition = { type = "Age", max_age = var.remote_cache_days * 86400 }
    }
  }]
}
