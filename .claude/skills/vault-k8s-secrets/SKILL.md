---
name: vault-k8s-secrets
description: How Kubernetes workloads on sea1 and fmt2 get secrets from Vault through the Vault Secrets Operator — the vso-auth identity, the read-only k8s-read policy, and what silently breaks when adding a VaultStaticSecret in a new namespace or under a new KV path. Use when adding or debugging a VaultStaticSecret, or changing the Vault kubernetes auth role.
---

# Vault secrets on sea1 and fmt2

The Vault Secrets Operator logs in to Vault mount `kubernetes-sea1`, role
`k8s-read`, as the ServiceAccount `vso-auth` **in the namespace of each
VaultStaticSecret**, with a token whose audience is `vault`. The role accepts
only that name and audience and grants policy `k8s-read`
(`infrastructure/vault/policy-k8s-read.hcl`): read on
`secret/data/{app,apps,shared}/*`.

## Adding a secret

- **New namespace:** add a `vso-auth` ServiceAccount for it to
  `argocd/apps/infra/vault/sea1/vso-auth-serviceaccounts.yaml` first. Without
  it the VaultStaticSecret never syncs; an existing Secret goes stale rather
  than being deleted.
- **New KV prefix:** anything outside `app/`, `apps/` or `shared/` is denied
  until the policy file is extended and re-applied with
  `bao policy write k8s-read infrastructure/vault/policy-k8s-read.hcl`.
- Pods never need a Vault login. Do not bind the role to `default` or widen it
  to `*`: every pod token in that namespace becomes a Vault credential.

## Checking it

```sh
kubectl get vaultstaticsecret -A      # all Synced
bao read auth/kubernetes-sea1/role/k8s-read   # names [vso-auth], audience vault, policies [k8s-read]
```

A token from `kubectl create token default -n <ns>` must be refused by
`auth/kubernetes-sea1/login`. A role change only shows up in the operator
after `kubectl -n vault rollout restart deploy/vault-secrets-operator-controller-manager`,
because it caches its Vault tokens.

## fmt2

Same wiring on mount `kubernetes`: role `k8s-read`, accounts in
`argocd/apps/infra/vault/fmt2/vso-auth-serviceaccounts.yaml`, policy
`k8s-read-fmt2` (adds `secret/data/rook/*`). Use
`kubectl --context admin@genprog-fmt2` for the checks above.
