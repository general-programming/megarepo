# Apps

Each app lives at `apps/<project>/<app>/`, where `<project>` matches an AppProject + ApplicationSet pair defined in `projects/`.

## Layout

```
apps/<project>/<app>/base/       # shared manifests (kustomize base)
apps/<project>/<app>/<cluster>/  # per-cluster overlay (sea1, ...)
```

The ApplicationSets in `projects/` generate one Application per app directory per registered cluster, sourcing `apps/<project>/<app>/<cluster name>`. The cluster name is whatever the in-cluster was registered as on that datacenter's Argo instance (`argocd cluster set in-cluster --name <datacenter>`).

## Adding an app

1. Create `apps/<project>/<app>/base/` with a `kustomization.yaml` holding the shared manifests.
2. Create an overlay directory named after each cluster the app should run on, with a `kustomization.yaml` referencing `../base` plus any cluster-specific resources/patches.
3. The Application deploys into a namespace named after the app directory. Register the namespace in `apps/infra/namespace/base/` so it is tracked.

An app gets an Application only on clusters it has an overlay directory for; do not add empty overlays.

## Apps from nepeat/nepeat

`projects/nepeat.yaml` deploys each folder under `argocd/sea1/` in [nepeat/nepeat](https://github.com/nepeat/nepeat) to sea1. The folder `<app>` becomes the Application `nepeat-<app>` in the namespace `nepeat-<app>`. The `nepeat` project limits which kinds those apps can create, so two things are registered here before the app is merged there:

1. The namespace `nepeat-<app>`, in `apps/infra/namespace/sea1/`.
2. If the app reads Vault, a ServiceAccount and a `VaultAuth` in `apps/infra/vault/sea1/`, with a Vault role that reads only the app's own path. Copy `nepeat-binventory.yaml` there and its policy and role in `infrastructure/vault/`. The app's `VaultStaticSecret` then names that `VaultAuth` in `vaultAuthRef`. Do not add a `vso-auth` ServiceAccount: it lets anyone who can merge to nepeat/nepeat read every path the `k8s-read` Vault policy covers. `nepeat-vso-auth-policy.yaml` in the same folder refuses that name in `nepeat-*` namespaces, including when an operator creates it.

## Secrets

Never commit plaintext secrets. Put the secret in Vault and reference it with a `VaultStaticSecret` resource (see any existing `secret.yaml` for the pattern).
