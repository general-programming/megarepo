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
  authorization_flow = authentik_flow.authorization.uuid
  invalidation_flow  = data.authentik_flow.invalidation_flow.id
  signing_key        = data.authentik_certificate_key_pair.generated.id
  property_mappings  = data.authentik_property_mapping_provider_scope.default_scopes.ids
  # Left out, authentik stores an empty list and refuses every login.
  # The iOS app signs in with the device code, approved at /device (see ../../authentik_brand.tf).
  grant_types = ["authorization_code", "refresh_token", "urn:ietf:params:oauth:grant-type:device_code"]
  # Also the life of a device code. The app waits this long for everything: signing in
  # here, the consent, and the confirmation on sugar.owo.me. The default is one minute.
  access_code_validity = "minutes=10"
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

# Signing in on the website stays without a question. A device code always gets one,
# because anyone can start a device sign-in and send the link around. authentik's own
# flow with consent does not do: it remembers the answer for four weeks, and the next
# link is then approved by opening it.
resource "authentik_flow" "authorization" {
  slug = "sugar-authorization"
  name = "Authorize Sugar"
  # Only seen above the question for a device.
  title          = "Sign in a device to %(app)s"
  designation    = "authorization"
  authentication = "require_authenticated"
}

resource "authentik_stage_consent" "device" {
  name = "sugar-device-consent"
  mode = "always_require"
}

resource "authentik_flow_stage_binding" "device_consent" {
  target               = authentik_flow.authorization.uuid
  stage                = authentik_stage_consent.device.id
  order                = 0
  evaluate_on_plan     = true
  re_evaluate_policies = false
}

# True, which asks, for everything that is not a sign-in on the website.
resource "authentik_policy_expression" "not_website" {
  name       = "sugar-not-website-sign-in"
  expression = <<-EOF
    return "goauthentik.io/providers/oauth2/params" not in request.context
  EOF
}

resource "authentik_policy_binding" "device_consent_not_website" {
  target         = authentik_flow_stage_binding.device_consent.id
  policy         = authentik_policy_expression.not_website.id
  order          = 0
  failure_result = true
}

data "authentik_flow" "invalidation_flow" {
  slug = "default-provider-invalidation-flow"
}

data "authentik_certificate_key_pair" "generated" {
  name              = "authentik Self-signed Certificate"
  fetch_certificate = true
  fetch_key         = false
}
