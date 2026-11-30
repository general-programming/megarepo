# argocd
This repo stores all the Argo configuration files for our Kubernetes clusters.

## Deploying ArgoCD
```
kubectl create namespace argocd
kubectl apply -k argocd/argocd/<datacenter>

# start port forward
kubectl port-forward svc/argocd-server -n argocd 8080:443

# seed the deploy key Argo pulls this repo with, then add root
just repo-key-seed <datacenter>
nix shell nixpkgs#argocd
argocd login localhost:8080 --username admin --password $(kubectl -n argocd get -o json secret argocd-initial-admin-secret | jq .data.password -r | base64 -d)
argocd cluster set in-cluster --name <datacenter>
kubectl apply -f bootstrap.yaml
```

## The deploy key
The megarepo deploy key is the one secret Argo cannot fetch for itself, so a
human seeds it. Each cluster has its own read-only key at
`secret/bootstrap/argocd/<datacenter>` in Vault, a path the in-cluster secrets
operator cannot read.
```
just repo-key-check <datacenter>             # cluster and Vault hold the same key?
just repo-key-store <datacenter> ./keyfile   # new key: store it, add the public half on GitHub
just repo-key-seed <datacenter>              # Vault -> the cluster
```
On a cluster with no vkube login yet, set `REPO_KEY_CONTEXT` to a break-glass
context.

## get temp pass
```
kubectl -n argocd get -o json secret argocd-initial-admin-secret | jq .data.password -r | base64 -d
```

## Accessing ArgoCD
- SEA1: https://sea1-argo.generalprogramming.org
- FMT2: https://fmt2-argo.generalprogramming.org

Login is via authentik (OIDC through dex). Members of the `admins` group get `role:admin`; everyone else is read-only.

## Adding a namespace
Register every namespace with its PSA level in `apps/infra/namespace/`, unless another app already declares it; see `apps/infra/namespace/README.md`.
