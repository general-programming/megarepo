# Policy for auth/kubernetes-sea1/role/vso-nepeat-wiki: read-only on the wiki's
# own secret. secret/app/wiki/oidc, below it, is not readable: only the person
# who configures the wiki needs it.
path "secret/data/app/wiki" {
  capabilities = ["read"]
}
