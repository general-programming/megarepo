resource "authentik_application" "matrix" {
  name              = "Matrix (owo.me)"
  slug              = "matrix_owo"
  meta_launch_url   = "https://matrix.owo.me"
  protocol_provider = authentik_provider_oauth2.matrix.id
}

resource "random_uuid" "grafana_oauth2_client_secret_random" {
}

resource "vault_generic_secret" "oidc_secret" {
  path = "secret/app/matrix/oidc-secret"
  data_json = jsonencode({
    oidc_id     = "matrix_owo"
    oidc_secret = random_uuid.grafana_oauth2_client_secret_random.result
  })
}

resource "authentik_provider_oauth2" "matrix" {
  name               = "Matrix"
  client_id          = "matrix_owo"
  client_secret      = vault_generic_secret.oidc_secret.data.oidc_secret
  authorization_flow = data.authentik_flow.authorization_implicit_flow.id
  invalidation_flow  = data.authentik_flow.invalidation_flow.id
  signing_key        = data.authentik_certificate_key_pair.generated.id
  property_mappings  = data.authentik_property_mapping_provider_scope.default_scopes.ids
  # authentik's default without the device code, see ../../authentik_brand.tf.
  grant_types = ["authorization_code", "hybrid", "implicit", "client_credentials", "password", "refresh_token"]
  allowed_redirect_uris = [
    {
      matching_mode     = "strict",
      redirect_uri_type = "authorization",
      url               = "https://matrix-auth.owo.me/upstream/callback/01JCSXTW4RZVHV7H7YB2G3YWNE"
    }
  ]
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

output "oauth2_client_secret" {
  description = "OAuth2 Client Secret for the Matrix application"
  value       = vault_generic_secret.oidc_secret.data.oidc_secret
  sensitive   = true
}
