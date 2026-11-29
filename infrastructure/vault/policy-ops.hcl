# Operator data-plane access for the admins group: every secrets mount, named.
# No wildcard root path, so a new mount or a sys/ endpoint is not granted by default.

path "secret/*" {
  capabilities = ["create", "read", "update", "delete", "list"]
}

path "cluster-secrets/*" {
  capabilities = ["create", "read", "update", "delete", "list"]
}

path "webscale-scrape/*" {
  capabilities = ["create", "read", "update", "delete", "list"]
}

path "pissnet/*" {
  capabilities = ["create", "read", "update", "delete", "list"]
}

path "salt/kv/*" {
  capabilities = ["create", "read", "update", "delete", "list"]
}

path "pki/*" {
  capabilities = ["create", "read", "update", "delete", "list"]
}

path "pki_internal/*" {
  capabilities = ["create", "read", "update", "delete", "list"]
}

path "pki_nomad/*" {
  capabilities = ["create", "read", "update", "delete", "list"]
}

# sops encrypts and decrypts with the transit key here.
path "sops/*" {
  capabilities = ["create", "read", "update", "delete", "list"]
}

# vssh signs its short-lived certificates here.
path "ssh-client-signer/*" {
  capabilities = ["create", "read", "update", "delete", "list"]
}

path "sea1-postgres/*" {
  capabilities = ["create", "read", "update", "delete", "list"]
}

# vkube mints its tokens at identity/oidc/token/*; entities and groups live here too.
path "identity/*" {
  capabilities = ["create", "read", "update", "delete", "list"]
}

path "sys/leases/*" {
  capabilities = ["read", "update", "list"]
}

# raft list-peers and snapshot save, for backups.
path "sys/storage/raft/configuration" {
  capabilities = ["read"]
}

path "sys/storage/raft/snapshot" {
  capabilities = ["read"]
}
