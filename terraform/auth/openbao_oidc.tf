# Human sign-in to OpenBao through authentik. See docs/nix/vault-server.md.
#
#   bao login -method=oidc    # browser on the same machine
#   bao login -method=oidc role=headless callbackmode=direct skip_browser=true
#                             # browser anywhere that reaches OpenBao
#
# Rights come from authentik groups, one external identity group each. Being
# signed in to authentik is not enough: a role refuses anyone outside them.

locals {
  # authentik group => OpenBao policies
  oidc_groups = {
    admins      = ["access-cluster-secrets", "admins", "ops"]
    superadmins = ["superadmin"]
  }

  openbao_origins = [
    "https://10.3.2.24:8200",
    "https://10.3.0.24:8200",
    "https://vault-proxy.catgirls.dev:8200",
    "https://vault-proxy.catgirls.dev:8443",
  ]

  oidc_client_redirects = concat(
    ["http://localhost:8250/oidc/callback"],
    [for origin in local.openbao_origins : "${origin}/ui/vault/auth/oidc/oidc/callback"],
  )
  oidc_direct_redirects = [for origin in local.openbao_origins : "${origin}/v1/auth/oidc/oidc/callback"]
}

module "authentik_app_openbao" {
  source         = "./authentik/app-openbao"
  launch_url     = local.openbao_origins[0]
  redirect_uris  = concat(local.oidc_client_redirects, local.oidc_direct_redirects)
  allowed_groups = { for name in keys(local.oidc_groups) : name => module.authentik.group_uuids[name] }
}

resource "vault_jwt_auth_backend" "oidc" {
  path               = "oidc"
  type               = "oidc"
  description        = "Human sign-in through authentik"
  oidc_discovery_url = module.authentik_app_openbao.discovery_url
  oidc_client_id     = module.authentik_app_openbao.client_id
  oidc_client_secret = module.authentik_app_openbao.client_secret
  default_role       = "admin"

  # Shown on the login page.
  tune {
    listing_visibility = "unauth"
  }
}

resource "vault_jwt_auth_backend_role" "admin" {
  backend               = vault_jwt_auth_backend.oidc.path
  role_name             = "admin"
  role_type             = "oidc"
  user_claim            = "preferred_username"
  groups_claim          = "groups"
  bound_claims          = { groups = join(",", keys(local.oidc_groups)) }
  oidc_scopes           = ["profile", "email"]
  allowed_redirect_uris = local.oidc_client_redirects
}

# authentik calls OpenBao back instead of a port on the machine that runs the
# CLI. The provider has no argument for callback_mode.
resource "vault_generic_endpoint" "oidc_role_headless" {
  path                 = "auth/${vault_jwt_auth_backend.oidc.path}/role/headless"
  ignore_absent_fields = true

  data_json = jsonencode({
    role_type             = "oidc"
    user_claim            = "preferred_username"
    groups_claim          = "groups"
    bound_claims          = { groups = keys(local.oidc_groups) }
    oidc_scopes           = ["profile", "email"]
    allowed_redirect_uris = local.oidc_direct_redirects
    callback_mode         = "direct"
  })
}

resource "vault_identity_group" "oidc" {
  for_each = local.oidc_groups

  name     = "authentik-${each.key}"
  type     = "external"
  policies = each.value
}

resource "vault_identity_group_alias" "oidc" {
  for_each = local.oidc_groups

  name           = each.key
  mount_accessor = vault_jwt_auth_backend.oidc.accessor
  canonical_id   = vault_identity_group.oidc[each.key].id
}

# The entity erin already has from LDAP, so vkube keeps the same uid and name.
data "vault_identity_entity" "erin" {
  entity_name = "entity_9a25df12"
}

resource "vault_identity_entity_alias" "erin" {
  name           = "erin"
  mount_accessor = vault_jwt_auth_backend.oidc.accessor
  canonical_id   = data.vault_identity_entity.erin.id
}
