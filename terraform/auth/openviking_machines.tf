# Short-lived OpenViking tokens for machines. See docs/openviking.md.
#
# Each machine listed in var.openviking_machines gets its own AppRole, and with
# it its own Vault entity, because an AppRole login is identified by its role.
# Only these entities hold the policy that can mint a token. This is separate
# from nixos-core, so listing a machine does not change its vault-agent login.

locals {
  # Must match server.oidc.audience in the OpenViking configuration.
  openviking_audience = "openviking"

  # The LAN, and the tailnet's own range for machines that are off-site: Vault is
  # on the tailnet, so it sees a client's tailnet address. It listens on IPv4 only.
  openviking_machine_cidrs = ["10.0.0.0/8", "100.64.0.0/10"]
}

resource "vault_identity_oidc_key" "openviking" {
  name            = "openviking"
  algorithm       = "RS256"
  rotation_period = 86400
  # Longer than the token below, so one minted just before a rotation stays valid.
  verification_ttl   = 46800
  allowed_client_ids = [local.openviking_audience]
}

resource "vault_identity_oidc_role" "openviking" {
  name      = "openviking"
  key       = vault_identity_oidc_key.openviking.name
  client_id = local.openviking_audience
  # OpenViking refuses anything longer: MAX_LIFETIME_SECS in vault_auth.py.
  ttl = 43200

  # Renders "" for an entity that is not a listed machine, which OpenViking rejects.
  template = "{\"machine\": {{identity.entity.metadata.openviking_machine}}}"
}

resource "vault_policy" "openviking_token" {
  name = "openviking-token"

  policy = <<EOT
# Mint this machine's OpenViking token. read is all it needs.
path "identity/oidc/token/${vault_identity_oidc_role.openviking.name}" {
  capabilities = ["read"]
}
EOT
}

data "vault_auth_backend" "approle" {
  path = "approle"
}

resource "vault_approle_auth_backend_role" "openviking_machine" {
  for_each = var.openviking_machines

  backend        = data.vault_auth_backend.approle.path
  role_name      = "openviking-${each.key}"
  token_policies = ["default"]
  token_ttl      = 300
  token_max_ttl  = 300

  secret_id_bound_cidrs = local.openviking_machine_cidrs
  token_bound_cidrs     = local.openviking_machine_cidrs
}

resource "vault_identity_entity" "openviking_machine" {
  for_each = var.openviking_machines

  name = "openviking-${each.key}"
  # On the entity rather than the AppRole, so removing it takes effect at once.
  policies = [vault_policy.openviking_token.name]
  metadata = {
    openviking_machine = each.key
  }
}

resource "vault_identity_entity_alias" "openviking_machine" {
  for_each = var.openviking_machines

  name           = vault_approle_auth_backend_role.openviking_machine[each.key].role_id
  mount_accessor = data.vault_auth_backend.approle.accessor
  canonical_id   = vault_identity_entity.openviking_machine[each.key].id
}
