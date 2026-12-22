# Mint the identity tokens kube-apiserver maps to vault:view (bin/vkube).
path "identity/oidc/token/k8s-sea1-view" {
  capabilities = ["read"]
}
