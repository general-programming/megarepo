resource "random_id" "dokuwiki_backup" {
  byte_length = 12
}

resource "cloudflare_r2_bucket" "dokuwiki_backup" {
  account_id    = local.cloudflare_account_id
  name          = "archive-${random_id.dokuwiki_backup.hex}"
  location      = "wnam"
  storage_class = "Standard"

  lifecycle {
    prevent_destroy = true
  }
}

resource "cloudflare_r2_managed_domain" "dokuwiki_backup" {
  account_id  = local.cloudflare_account_id
  bucket_name = cloudflare_r2_bucket.dokuwiki_backup.name
  enabled     = false
}

locals {
  dokuwiki_retention_seconds = 32 * 86400
}

resource "cloudflare_r2_bucket_lock" "dokuwiki_backup" {
  account_id  = local.cloudflare_account_id
  bucket_name = cloudflare_r2_bucket.dokuwiki_backup.name
  rules = [{
    id      = "immutable"
    enabled = true
    prefix  = ""
    condition = {
      type            = "Age"
      max_age_seconds = local.dokuwiki_retention_seconds
    }
  }]
}

resource "cloudflare_r2_bucket_lifecycle" "dokuwiki_backup" {
  account_id  = local.cloudflare_account_id
  bucket_name = cloudflare_r2_bucket.dokuwiki_backup.name
  rules = [{
    id         = "expire"
    enabled    = true
    conditions = { prefix = "" }
    delete_objects_transition = {
      condition = { type = "Age", max_age = local.dokuwiki_retention_seconds }
    }
    abort_multipart_uploads_transition = {
      condition = { type = "Age", max_age = 86400 }
    }
  }]
}

resource "cloudflare_account_token" "dokuwiki_backup" {
  account_id = local.cloudflare_account_id
  name       = "dokuwiki-backup"
  depends_on = [
    cloudflare_r2_managed_domain.dokuwiki_backup,
    cloudflare_r2_bucket_lock.dokuwiki_backup,
    cloudflare_r2_bucket_lifecycle.dokuwiki_backup,
  ]
  policies = [{
    effect = "allow"
    permission_groups = [
      { id = data.cloudflare_account_api_token_permission_groups_list.r2_bucket_item_read.result[0].id },
      { id = data.cloudflare_account_api_token_permission_groups_list.r2_bucket_item_write.result[0].id },
    ]
    resources = jsonencode({
      "com.cloudflare.edge.r2.bucket.${local.cloudflare_account_id}_default_${cloudflare_r2_bucket.dokuwiki_backup.name}" = "*"
    })
  }]
}

resource "vault_kv_secret_v2" "dokuwiki_backup" {
  mount = "secret"
  name  = "app/dokuwiki/backup"
  data_json = jsonencode({
    RCLONE_CONFIG_DEST_TYPE              = "s3"
    RCLONE_CONFIG_DEST_PROVIDER          = "Cloudflare"
    RCLONE_CONFIG_DEST_REGION            = "auto"
    RCLONE_CONFIG_DEST_NO_CHECK_BUCKET   = "true"
    RCLONE_CONFIG_DEST_ACCESS_KEY_ID     = cloudflare_account_token.dokuwiki_backup.id
    RCLONE_CONFIG_DEST_SECRET_ACCESS_KEY = sha256(cloudflare_account_token.dokuwiki_backup.value)
    RCLONE_CONFIG_DEST_ENDPOINT          = "https://${local.cloudflare_account_id}.r2.cloudflarestorage.com"
    RCLONE_CONFIG_ARCHIVE_TYPE           = "crypt"
    RCLONE_CONFIG_ARCHIVE_REMOTE         = "dest:${cloudflare_r2_bucket.dokuwiki_backup.name}"
  })
}
