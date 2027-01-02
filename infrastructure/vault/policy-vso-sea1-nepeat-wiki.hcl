# Wiki.js rollback, DokuWiki gateway, and the two ends of the mTLS link.
path "secret/data/app/wiki" {
  capabilities = ["read"]
}

path "secret/data/app/wiki/oidc" {
  capabilities = ["read"]
}

path "secret/data/app/dokuwiki/gate" {
  capabilities = ["read"]
}

path "secret/data/app/dokuwiki/php" {
  capabilities = ["read"]
}

path "secret/data/app/dokuwiki/policy" {
  capabilities = ["read"]
}

path "secret/data/app/dokuwiki/backup" {
  capabilities = ["read"]
}

path "secret/data/app/dokuwiki/crypt" {
  capabilities = ["read"]
}

path "identity/oidc/.well-known/keys" {
  capabilities = ["read"]
}
