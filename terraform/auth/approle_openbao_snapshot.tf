# Identity of the daily raft snapshot on the OpenBao nodes
# (nix/modules/vault-server/snapshot.nix). It can take a snapshot and nothing
# else. Seed a node with `just snapshot-key <machine>` in nix/.

resource "vault_policy" "openbao_snapshot" {
  name = "openbao-snapshot"

  policy = <<EOT
path "sys/storage/raft/snapshot" {
  capabilities = ["read"]
}
EOT
}

resource "vault_approle_auth_backend_role" "openbao_snapshot" {
  backend                 = "approle"
  role_name               = "openbao-snapshot"
  token_policies          = [vault_policy.openbao_snapshot.name]
  token_no_default_policy = true
  token_ttl               = 300
  token_max_ttl           = 300

  # A node logs in over loopback; a standby sends the snapshot request on to
  # the leader, which sees the node's LAN address.
  secret_id_bound_cidrs = ["127.0.0.1/32", "10.3.2.24/32", "10.3.0.24/32"]
  token_bound_cidrs     = ["127.0.0.1/32", "10.3.2.24/32", "10.3.0.24/32"]
}
