# Policy for auth/kubernetes-sea1/role/vso-slop: read-only on the token that
# publishes to *.slop.owo.me.
path "secret/data/app/slop" {
  capabilities = ["read"]
}
