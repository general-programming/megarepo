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

# The household's papers and the keys of their archive: only vso-nepeat-papers.
path "secret/data/app/papers" {
  capabilities = ["deny"]
}

path "secret/data/app/papers/*" {
  capabilities = ["deny"]
}

# binventory's own secrets: only vso-nepeat-binventory.
path "secret/data/app/binventory" {
  capabilities = ["deny"]
}

path "secret/data/app/binventory/*" {
  capabilities = ["deny"]
}

# Sugar's own secrets, which open health data: only vso-nepeat-sugar.
path "secret/data/app/sugar" {
  capabilities = ["deny"]
}

path "secret/data/app/sugar/*" {
  capabilities = ["deny"]
}

# The wiki's own secrets, Wiki.js and DokuWiki: only vso-nepeat-wiki.
path "secret/data/app/wiki" {
  capabilities = ["deny"]
}

path "secret/data/app/wiki/*" {
  capabilities = ["deny"]
}

path "secret/data/app/dokuwiki" {
  capabilities = ["deny"]
}

path "secret/data/app/dokuwiki/*" {
  capabilities = ["deny"]
}
