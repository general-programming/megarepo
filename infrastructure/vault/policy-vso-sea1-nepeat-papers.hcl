path "secret/data/app/papers" {
  capabilities = ["read"]
}

path "secret/data/app/papers/*" {
  capabilities = ["read"]
}
