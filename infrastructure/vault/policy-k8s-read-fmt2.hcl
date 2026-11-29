# fmt2's secrets operator (mount kubernetes, role k8s-read): as k8s-read, plus
# the Rook keys only fmt2 syncs.
path "secret/data/app/*" {
  capabilities = ["read"]
}

path "secret/data/apps/*" {
  capabilities = ["read"]
}

path "secret/data/shared/*" {
  capabilities = ["read"]
}

path "secret/data/rook/*" {
  capabilities = ["read"]
}
