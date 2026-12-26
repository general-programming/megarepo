# Policy for auth/kubernetes-sea1/role/vso-capy-docks: read-only on the Capy
# dock token.
path "secret/data/app/capy-docks" {
  capabilities = ["read"]
}
