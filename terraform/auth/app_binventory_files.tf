resource "random_id" "binventory_files" {
  byte_length = 12
}

resource "cloudflare_r2_bucket" "binventory_files" {
  account_id = local.cloudflare_account_id
  name       = "files-${random_id.binventory_files.hex}"
  location   = "wnam"

  lifecycle {
    prevent_destroy = true
  }
}

resource "cloudflare_account_token" "binventory_files" {
  account_id = local.cloudflare_account_id
  name       = "binventory-files"
  policies = [{
    effect = "allow"
    permission_groups = [
      { id = data.cloudflare_account_api_token_permission_groups_list.r2_bucket_item_read.result[0].id },
      { id = data.cloudflare_account_api_token_permission_groups_list.r2_bucket_item_write.result[0].id },
    ]
    resources = jsonencode({
      "com.cloudflare.edge.r2.bucket.${local.cloudflare_account_id}_default_${cloudflare_r2_bucket.binventory_files.name}" = "*"
    })
  }]
}

resource "vault_kv_secret_v2" "binventory_files" {
  mount = "secret"
  name  = "app/binventory/r2"
  data_json = jsonencode({
    BUCKET_HOST           = "${local.cloudflare_account_id}.r2.cloudflarestorage.com"
    BUCKET_PORT           = "443"
    BUCKET_REGION         = "auto"
    BUCKET_NAME           = cloudflare_r2_bucket.binventory_files.name
    AWS_ACCESS_KEY_ID     = cloudflare_account_token.binventory_files.id
    AWS_SECRET_ACCESS_KEY = sha256(cloudflare_account_token.binventory_files.value)
  })
}
