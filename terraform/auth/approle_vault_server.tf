# PKI role and AppRole for the Vault server nodes (nix/modules/vault-server).
#
# Only used with `vaultServer.pki.enable`: each node's vault-agent issues and
# renews that node's own listener certificate. Deliberately not `nixos-core`:
# that policy reads all of secret/data/infra/*, including the salt master key.

resource "vault_pki_secret_backend_role" "vault_server" {
  backend = "pki_internal"
  name    = "vault-server"

  # Node names plus the one front name every node answers for. Bare domains
  # are needed for the front name; the glob keeps the rest to vault hosts.
  allowed_domains    = ["*-vault-*.generalprogramming.org", "vault-proxy.catgirls.dev"]
  allow_glob_domains = true
  allow_bare_domains = true
  allow_subdomains   = false
  allow_localhost    = false
  allow_ip_sans      = true

  key_type = "ec"
  key_bits = 256

  # 90d, renewed by the agent at two thirds of the lifetime.
  ttl     = 7776000
  max_ttl = 7776000
}

resource "vault_policy" "vault_server" {
  name = "vault-server"

  policy = <<EOT
path "pki_internal/issue/${vault_pki_secret_backend_role.vault_server.name}" {
  capabilities = ["create", "update"]
}
EOT
}

resource "vault_approle_auth_backend_role" "vault_server" {
  backend        = "approle"
  role_name      = "vault-server"
  token_policies = ["default", vault_policy.vault_server.name]

  # The agent logs in over loopback; a standby forwards the login to the
  # leader, which may see the node's LAN address instead.
  secret_id_bound_cidrs = ["127.0.0.1/32", "10.3.2.24/32", "10.3.0.24/32"]
  token_bound_cidrs     = ["127.0.0.1/32", "10.3.2.24/32", "10.3.0.24/32"]
}
