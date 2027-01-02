# The sign-in of Sugar (https://sugar.owo.me). The app is in nepeat/nepeat at
# aislop/sugar, its manifests at argocd/sea1/sugar.
#
# The pod gets the client secret as OIDC_CLIENT_SECRET from secret/app/sugar, which
# Terraform does not write. Copy a new secret there from secret/infra/authentik-sugar.

# Not a UUID, whose ID is the secret itself and is printed when it is made.
resource "random_password" "client_secret" {
  length  = 48
  special = false
}

# Not below secret/app, which workloads in the clusters can read.
resource "vault_generic_secret" "oidc" {
  path = "secret/infra/authentik-sugar"
  data_json = jsonencode({
    client_id     = "sugar"
    client_secret = random_password.client_secret.result
  })
}

resource "authentik_application" "sugar" {
  name              = "Sugar"
  slug              = "sugar"
  meta_launch_url   = "https://sugar.owo.me"
  protocol_provider = authentik_provider_oauth2.sugar.id
}

resource "authentik_provider_oauth2" "sugar" {
  name               = "sugar"
  client_id          = "sugar"
  client_secret      = vault_generic_secret.oidc.data.client_secret
  authorization_flow = data.authentik_flow.authorization_implicit_flow.id
  invalidation_flow  = data.authentik_flow.invalidation_flow.id
  signing_key        = data.authentik_certificate_key_pair.generated.id
  property_mappings  = data.authentik_property_mapping_provider_scope.default_scopes.ids
  # Left out, authentik stores an empty list and refuses every login.
  # The iOS app signs in with the device code. Its page also needs flow_device_code
  # on the authentik brand, and answers 404 while that is empty.
  grant_types = ["authorization_code", "refresh_token", "urn:ietf:params:oauth:grant-type:device_code"]
  allowed_redirect_uris = [
    {
      matching_mode     = "strict",
      redirect_uri_type = "authorization",
      url               = "https://sugar.owo.me/auth/callback"
    }
  ]
}

# Everyone in the GitHub organization can get an authentik account, and an
# application without a binding is open to all of them. People can also change
# their own email in authentik, and sugar admits new people by email. To let
# somebody else in, add a binding for that one person, never for a group.
resource "authentik_policy_binding" "owner_only" {
  target = authentik_application.sugar.uuid
  user   = data.authentik_user.owner.id
  order  = 0
}

data "authentik_user" "owner" {
  username = var.username
}

# Without offline_access: sugar never asks for a refresh token.
data "authentik_property_mapping_provider_scope" "default_scopes" {
  managed_list = [
    "goauthentik.io/providers/oauth2/scope-openid",
    "goauthentik.io/providers/oauth2/scope-email",
    "goauthentik.io/providers/oauth2/scope-profile",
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
