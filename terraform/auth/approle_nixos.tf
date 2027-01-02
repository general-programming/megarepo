# AppRole for core NixOS machines (sea1-core, sea420-core, ...).
# Seeded onto machines by `just provision` / `just rekey` (nix/justfile).
#
# The `approle` auth mount itself predates terraform (it also hosts the
# ansible-managed `cluster-node` role), so it is referenced by path here
# instead of as a resource.

resource "vault_policy" "nixos_core" {
  name = "nixos-core"

  policy = <<EOT
# Infra-level secrets for core machines: NetBox API key and other
# credentials used for dynamic keying of node services.
path "secret/data/infra/*" {
  capabilities = ["read"]
}

path "secret/metadata/infra/*" {
  capabilities = ["read", "list"]
}
EOT
}

resource "vault_approle_auth_backend_role" "nixos_core" {
  backend        = "approle"
  role_name      = "nixos-core"
  token_policies = ["default", vault_policy.nixos_core.name]

  # Machines only ever talk to Vault from the internal network.
  # Intentionally broad for now; tighten per-site later.
  secret_id_bound_cidrs = ["10.0.0.0/8"]
  token_bound_cidrs     = ["10.0.0.0/8"]
}

# hv0-egg-irl has its own role: it is a router in someone else's rack and must
# not read the other core machines' secrets. Its disk key for /data comes
# through this role, so without it the machine boots with /data locked.
resource "vault_policy" "hv0_egg_irl" {
  name = "hv0-egg-irl"

  policy = <<EOT
path "secret/data/machines/hv0-egg-irl/*" {
  capabilities = ["read"]
}

path "secret/metadata/machines/hv0-egg-irl/*" {
  capabilities = ["read", "list"]
}

path "secret/data/infra/netbox" {
  capabilities = ["read"]
}
EOT
}

resource "vault_approle_auth_backend_role" "hv0_egg_irl" {
  backend        = "approle"
  role_name      = "hv0-egg-irl"
  token_policies = ["default", vault_policy.hv0_egg_irl.name]

  # 192.168.3.1 is the address it uses towards the fabric.
  secret_id_bound_cidrs = ["10.0.0.0/8", "192.168.3.0/24"]
  token_bound_cidrs     = ["10.0.0.0/8", "192.168.3.0/24"]
}
