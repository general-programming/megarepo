# The sign-in of the owner's own space in inventory (https://inventory.owo.me), which is
# aislop/binventory in nepeat/nepeat. Everybody else there signs in with Google.
#
# An owner types the issuer, client ID and secret into the page of the space, and
# inventory keeps the secret encrypted in its database. A new secret here has to be
# typed in and tested there again:
#   issuer  https://auth.generalprogramming.org/application/o/inventory/
#   client  bao kv get secret/infra/authentik-inventory

# Not a UUID, whose ID is the secret itself and is printed when it is made.
resource "random_password" "client_secret" {
  length  = 48
  special = false
}

# Not below secret/app, which workloads in the clusters can read. Only the owner needs it, once.
resource "vault_generic_secret" "oidc" {
  path = "secret/infra/authentik-inventory"
  data_json = jsonencode({
    client_id     = "inventory"
    client_secret = random_password.client_secret.result
  })
}

resource "authentik_application" "inventory" {
  name              = "Inventory"
  slug              = "inventory"
  meta_launch_url   = "https://inventory.owo.me"
  protocol_provider = authentik_provider_oauth2.inventory.id
}

resource "authentik_provider_oauth2" "inventory" {
  name               = "inventory"
  client_id          = "inventory"
  client_secret      = vault_generic_secret.oidc.data.client_secret
  authorization_flow = data.authentik_flow.authorization_implicit_flow.id
  invalidation_flow  = data.authentik_flow.invalidation_flow.id
  signing_key        = data.authentik_certificate_key_pair.generated.id
  property_mappings  = data.authentik_property_mapping_provider_scope.default_scopes.ids
  # Left out, authentik stores an empty list and refuses every login.
  # With a refresh token inventory asks every 15 minutes whether somebody may still be there.
  # Without one a sign-in counts for 24 hours, for connected assistants too.
  grant_types = ["authorization_code", "refresh_token"]
  allowed_redirect_uris = [
    {
      # The number of the space is at the end.
      matching_mode     = "strict",
      redirect_uri_type = "authorization",
      url               = "https://inventory.owo.me/auth/callback/home/1"
    }
  ]
}

# Everyone in the GitHub organization can get an authentik account, and an
# application without a binding is open to all of them. To let somebody else in,
# add a binding for them here, and send them an invite to the space: inventory
# refuses accounts that it does not know.
resource "authentik_policy_binding" "owner_only" {
  target = authentik_application.inventory.uuid
  user   = data.authentik_user.owner.id
  order  = 0
}

data "authentik_user" "owner" {
  username = var.username
}

data "authentik_property_mapping_provider_scope" "default_scopes" {
  managed_list = [
    "goauthentik.io/providers/oauth2/scope-openid",
    "goauthentik.io/providers/oauth2/scope-email",
    "goauthentik.io/providers/oauth2/scope-profile",
    "goauthentik.io/providers/oauth2/scope-offline_access",
  ]
}

data "authentik_flow" "authorization_implicit_flow" {
  slug = "default-provider-authorization-implicit-consent"
}

data "authentik_flow" "invalidation_flow" {
  slug = "default-provider-invalidation-flow"
}

data "authentik_certificate_key_pair" "generated" {
  name              = "authentik Self-signed Certificate"
  fetch_certificate = true
  fetch_key         = false
}
