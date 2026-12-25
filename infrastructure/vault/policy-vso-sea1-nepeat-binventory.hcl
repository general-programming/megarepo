# Policy for auth/kubernetes-sea1/role/vso-nepeat-binventory: read-only on
# binventory's own secrets.
path "secret/data/app/binventory" {
  capabilities = ["read"]
}

path "secret/data/app/binventory/*" {
  capabilities = ["read"]
}
