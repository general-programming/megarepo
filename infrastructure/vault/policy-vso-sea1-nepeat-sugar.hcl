# Policy for auth/kubernetes-sea1/role/vso-nepeat-sugar: read-only on sugar's
# own secrets.
path "secret/data/app/sugar" {
  capabilities = ["read"]
}

path "secret/data/app/sugar/*" {
  capabilities = ["read"]
}
