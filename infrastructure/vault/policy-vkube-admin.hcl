# Mint the identity tokens kube-apiserver maps to vault:cluster-admin (bin/vkube).
# read is all identity/oidc/token needs; no sudo, no access to the roles themselves.
path "identity/oidc/token/k8s-fmt2-admin" {
  capabilities = ["read"]
}

path "identity/oidc/token/k8s-sea1-admin" {
  capabilities = ["read"]
}
