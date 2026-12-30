# Everything. Each path is spelled out because the most specific match wins: a
# narrower rule in another policy would otherwise cut these rights down.

path "*" {
  capabilities = ["create", "read", "update", "patch", "delete", "list", "sudo"]
}

path "auth/*" {
  capabilities = ["create", "read", "update", "patch", "delete", "list", "sudo"]
}

path "auth/token/lookup-self" {
  capabilities = ["create", "read", "update", "patch", "delete", "list", "sudo"]
}

path "auth/token/renew-self" {
  capabilities = ["create", "read", "update", "patch", "delete", "list", "sudo"]
}

path "auth/token/revoke-self" {
  capabilities = ["create", "read", "update", "patch", "delete", "list", "sudo"]
}

path "cluster-secrets/*" {
  capabilities = ["create", "read", "update", "patch", "delete", "list", "sudo"]
}

path "cubbyhole/*" {
  capabilities = ["create", "read", "update", "patch", "delete", "list", "sudo"]
}

path "identity/*" {
  capabilities = ["create", "read", "update", "patch", "delete", "list", "sudo"]
}

path "identity/entity/id/{{identity.entity.id}}" {
  capabilities = ["create", "read", "update", "patch", "delete", "list", "sudo"]
}

path "identity/entity/name/{{identity.entity.name}}" {
  capabilities = ["create", "read", "update", "patch", "delete", "list", "sudo"]
}

path "identity/group" {
  capabilities = ["create", "read", "update", "patch", "delete", "list", "sudo"]
}

path "identity/group-alias" {
  capabilities = ["create", "read", "update", "patch", "delete", "list", "sudo"]
}

path "identity/group-alias/*" {
  capabilities = ["create", "read", "update", "patch", "delete", "list", "sudo"]
}

path "identity/group/*" {
  capabilities = ["create", "read", "update", "patch", "delete", "list", "sudo"]
}

path "identity/oidc/token/k8s-fmt2-admin" {
  capabilities = ["create", "read", "update", "patch", "delete", "list", "sudo"]
}

path "identity/oidc/token/k8s-fmt2-view" {
  capabilities = ["create", "read", "update", "patch", "delete", "list", "sudo"]
}

path "identity/oidc/token/k8s-sea1-admin" {
  capabilities = ["create", "read", "update", "patch", "delete", "list", "sudo"]
}

path "identity/oidc/token/k8s-sea1-view" {
  capabilities = ["create", "read", "update", "patch", "delete", "list", "sudo"]
}

path "pissnet/*" {
  capabilities = ["create", "read", "update", "patch", "delete", "list", "sudo"]
}

path "pki/*" {
  capabilities = ["create", "read", "update", "patch", "delete", "list", "sudo"]
}

path "pki_internal/*" {
  capabilities = ["create", "read", "update", "patch", "delete", "list", "sudo"]
}

path "salt/kv/*" {
  capabilities = ["create", "read", "update", "patch", "delete", "list", "sudo"]
}

path "sea1-postgres/*" {
  capabilities = ["create", "read", "update", "patch", "delete", "list", "sudo"]
}

path "secret/*" {
  capabilities = ["create", "read", "update", "patch", "delete", "list", "sudo"]
}

path "secret/data/app/*" {
  capabilities = ["create", "read", "update", "patch", "delete", "list", "sudo"]
}

path "secret/data/apps/*" {
  capabilities = ["create", "read", "update", "patch", "delete", "list", "sudo"]
}

path "secret/metadata/app/*" {
  capabilities = ["create", "read", "update", "patch", "delete", "list", "sudo"]
}

path "secret/metadata/apps/*" {
  capabilities = ["create", "read", "update", "patch", "delete", "list", "sudo"]
}

path "sops/*" {
  capabilities = ["create", "read", "update", "patch", "delete", "list", "sudo"]
}

path "ssh-client-signer/*" {
  capabilities = ["create", "read", "update", "patch", "delete", "list", "sudo"]
}

path "sys/auth" {
  capabilities = ["create", "read", "update", "patch", "delete", "list", "sudo"]
}

path "sys/auth/*" {
  capabilities = ["create", "read", "update", "patch", "delete", "list", "sudo"]
}

path "sys/capabilities-self" {
  capabilities = ["create", "read", "update", "patch", "delete", "list", "sudo"]
}

path "sys/control-group/request" {
  capabilities = ["create", "read", "update", "patch", "delete", "list", "sudo"]
}

path "sys/health" {
  capabilities = ["create", "read", "update", "patch", "delete", "list", "sudo"]
}

path "sys/internal/ui/resultant-acl" {
  capabilities = ["create", "read", "update", "patch", "delete", "list", "sudo"]
}

path "sys/leases/*" {
  capabilities = ["create", "read", "update", "patch", "delete", "list", "sudo"]
}

path "sys/leases/lookup" {
  capabilities = ["create", "read", "update", "patch", "delete", "list", "sudo"]
}

path "sys/leases/renew" {
  capabilities = ["create", "read", "update", "patch", "delete", "list", "sudo"]
}

path "sys/mounts" {
  capabilities = ["create", "read", "update", "patch", "delete", "list", "sudo"]
}

path "sys/mounts/*" {
  capabilities = ["create", "read", "update", "patch", "delete", "list", "sudo"]
}

path "sys/policies/acl" {
  capabilities = ["create", "read", "update", "patch", "delete", "list", "sudo"]
}

path "sys/policies/acl/*" {
  capabilities = ["create", "read", "update", "patch", "delete", "list", "sudo"]
}

path "sys/renew" {
  capabilities = ["create", "read", "update", "patch", "delete", "list", "sudo"]
}

path "sys/storage/raft/configuration" {
  capabilities = ["create", "read", "update", "patch", "delete", "list", "sudo"]
}

path "sys/storage/raft/snapshot" {
  capabilities = ["create", "read", "update", "patch", "delete", "list", "sudo"]
}

path "sys/tools/hash" {
  capabilities = ["create", "read", "update", "patch", "delete", "list", "sudo"]
}

path "sys/tools/hash/*" {
  capabilities = ["create", "read", "update", "patch", "delete", "list", "sudo"]
}

path "sys/wrapping/lookup" {
  capabilities = ["create", "read", "update", "patch", "delete", "list", "sudo"]
}

path "sys/wrapping/unwrap" {
  capabilities = ["create", "read", "update", "patch", "delete", "list", "sudo"]
}

path "sys/wrapping/wrap" {
  capabilities = ["create", "read", "update", "patch", "delete", "list", "sudo"]
}

path "webscale-scrape/*" {
  capabilities = ["create", "read", "update", "patch", "delete", "list", "sudo"]
}
