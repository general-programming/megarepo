resource "random_id" "binventory_backup" {
  byte_length = 12
}

resource "cloudflare_r2_bucket" "binventory_backup" {
  account_id = local.cloudflare_account_id
  name       = "archive-${random_id.binventory_backup.hex}"
  location   = "wnam"

  lifecycle {
    prevent_destroy = true
  }
}

locals {
  binventory_retention_seconds = 32 * 86400
}

resource "cloudflare_r2_bucket_lock" "binventory_backup" {
  account_id  = local.cloudflare_account_id
  bucket_name = cloudflare_r2_bucket.binventory_backup.name
  rules = [{
    id      = "immutable"
    enabled = true
    prefix  = ""
    condition = {
      type            = "Age"
      max_age_seconds = local.binventory_retention_seconds
    }
  }]
}

resource "cloudflare_r2_bucket_lifecycle" "binventory_backup" {
  account_id  = local.cloudflare_account_id
  bucket_name = cloudflare_r2_bucket.binventory_backup.name
  rules = [{
    id         = "expire"
    enabled    = true
    conditions = { prefix = "" }
    delete_objects_transition = {
      condition = { type = "Age", max_age = local.binventory_retention_seconds }
    }
    abort_multipart_uploads_transition = {
      condition = { type = "Age", max_age = 86400 }
    }
  }]
}

resource "cloudflare_account_token" "binventory_backup" {
  account_id = local.cloudflare_account_id
  name       = "binventory-backup"
  depends_on = [cloudflare_r2_bucket_lock.binventory_backup, cloudflare_r2_bucket_lifecycle.binventory_backup]
  policies = [{
    effect = "allow"
    permission_groups = [
      { id = data.cloudflare_account_api_token_permission_groups_list.r2_bucket_item_read.result[0].id },
      { id = data.cloudflare_account_api_token_permission_groups_list.r2_bucket_item_write.result[0].id },
    ]
    resources = jsonencode({
      "com.cloudflare.edge.r2.bucket.${local.cloudflare_account_id}_default_${cloudflare_r2_bucket.binventory_backup.name}" = "*"
    })
  }]
}

resource "vault_kv_secret_v2" "binventory_backup" {
  mount = "secret"
  name  = "app/binventory/backup"
  data_json = jsonencode({
    RCLONE_CONFIG_DEST_TYPE              = "s3"
    RCLONE_CONFIG_DEST_PROVIDER          = "Cloudflare"
    RCLONE_CONFIG_DEST_REGION            = "auto"
    RCLONE_CONFIG_DEST_NO_CHECK_BUCKET   = "true"
    RCLONE_CONFIG_DEST_ACCESS_KEY_ID     = cloudflare_account_token.binventory_backup.id
    RCLONE_CONFIG_DEST_SECRET_ACCESS_KEY = sha256(cloudflare_account_token.binventory_backup.value)
    RCLONE_CONFIG_DEST_ENDPOINT          = "https://${local.cloudflare_account_id}.r2.cloudflarestorage.com"
    RCLONE_CONFIG_ARCHIVE_TYPE           = "crypt"
    RCLONE_CONFIG_ARCHIVE_REMOTE         = "dest:${cloudflare_r2_bucket.binventory_backup.name}"
  })
}
