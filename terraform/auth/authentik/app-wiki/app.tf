# DokuWiki and the Wiki.js rollback on sea1, tailnet only. The app is in nepeat/nepeat at
# argocd/sea1/wiki.

resource "random_uuid" "client_secret" {
}

# Mounted only by DokuWiki's proxy; the previous wiki stores this in its database.
resource "vault_generic_secret" "oidc" {
  path = "secret/app/wiki/oidc"
  data_json = jsonencode({
    client_id     = "wiki"
    client_secret = random_uuid.client_secret.result
  })
}

resource "authentik_application" "wiki" {
  name              = "Wiki"
  slug              = "wiki"
  meta_launch_url   = "https://wiki.tail285d8f.ts.net"
  protocol_provider = authentik_provider_oauth2.wiki.id
}

resource "authentik_provider_oauth2" "wiki" {
  name               = "wiki"
  client_id          = "wiki"
  client_secret      = vault_generic_secret.oidc.data.client_secret
  authorization_flow = data.authentik_flow.authorization_implicit_flow.id
  invalidation_flow  = data.authentik_flow.invalidation_flow.id
  signing_key        = data.authentik_certificate_key_pair.generated.id
  property_mappings  = data.authentik_property_mapping_provider_scope.default_scopes.ids
  # Left out, authentik stores an empty list and refuses every login.
  grant_types = ["authorization_code"]
  allowed_redirect_uris = [
    {
      matching_mode     = "strict",
      redirect_uri_type = "authorization",
      url               = "https://wiki-next.tail285d8f.ts.net/oauth2/callback"
    },
    {
      matching_mode     = "strict",
      redirect_uri_type = "authorization",
      url               = "https://wiki.tail285d8f.ts.net/oauth2/callback"
    },
    {
      # The UUID is the login strategy's ID, which Wiki.js picks.
      matching_mode     = "regex",
      redirect_uri_type = "authorization",
      url               = "https://wiki\\.tail285d8f\\.ts\\.net/_api/auth/[0-9a-f-]{36}/callback"
    }
  ]
}

# Everyone in the GitHub organization can get an authentik account, and an
# application without a binding is open to all of them.
resource "authentik_policy_binding" "owner_only" {
  target = authentik_application.wiki.uuid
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
