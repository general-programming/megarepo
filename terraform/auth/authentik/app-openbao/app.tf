locals {
  client_id = "openbao"
}

resource "random_password" "client_secret" {
  length  = 64
  special = false
}

resource "authentik_application" "openbao" {
  name              = "OpenBao"
  slug              = local.client_id
  meta_icon         = "https://raw.githubusercontent.com/openbao/artwork/main/color/openbao-color.svg"
  meta_launch_url   = "${var.launch_url}/ui/"
  protocol_provider = authentik_provider_oauth2.openbao.id
}

resource "authentik_provider_oauth2" "openbao" {
  name               = local.client_id
  client_id          = local.client_id
  client_secret      = random_password.client_secret.result
  authorization_flow = data.authentik_flow.authorization_implicit_flow.id
  invalidation_flow  = data.authentik_flow.invalidation_flow.id
  signing_key        = data.authentik_certificate_key_pair.generated.id
  property_mappings  = data.authentik_property_mapping_provider_scope.default_scopes.ids
  # Left out, authentik stores an empty list and refuses every login.
  grant_types = ["authorization_code"]
  allowed_redirect_uris = [
    for url in var.redirect_uris : {
      matching_mode     = "strict"
      redirect_uri_type = "authorization"
      url               = url
    }
  ]
}

# An application without a binding is open to everyone with an account. The
# OpenBao role checks the same groups again.
resource "authentik_policy_binding" "groups" {
  for_each = var.allowed_groups

  target = authentik_application.openbao.uuid
  group  = each.value
  order  = 0
}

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

output "client_id" {
  value = local.client_id
}

output "client_secret" {
  value     = random_password.client_secret.result
  sensitive = true
}

output "discovery_url" {
  value = "https://auth.generalprogramming.org/application/o/${authentik_application.openbao.slug}/"
}
