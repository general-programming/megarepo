# Policy for the Kubernetes secrets operator (auth role k8s-read): read-only on
# the KV paths VaultStaticSecrets reference. Replaces ops, which was path "*".
path "secret/data/app/*" {
  capabilities = ["read"]
}

path "secret/data/apps/*" {
  capabilities = ["read"]
}

path "secret/data/shared/*" {
  capabilities = ["read"]
}
