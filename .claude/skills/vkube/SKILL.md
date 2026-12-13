---
name: vkube
description: Vault-gated kubectl for fmt2 and sea1 — bin/vkube mints Vault identity tokens that kube-apiserver verifies with a structured JWT authenticator. Use when wiring, debugging or extending vkube access, changing kube-apiserver authentication on these Talos clusters, or touching the Vault identity OIDC issuer, key or roles.
---

# vkube

Design, file map and the per-node steps: `docs/vkube.md`. Live on every
control plane of both clusters. End state:
`infrastructure/talos/<cluster>/patches/controlplane/04-vkube.yaml`; staged rollout and rollback patches:
`infrastructure/talos/vkube/`.

## Talos 1.14 on these clusters

- kube-apiserver comes from legacy v1alpha1 `.cluster.apiServer`. On that
  path Talos sets `--anonymous-auth=false`, never `--authentication-config`,
  and adds no probes. It still renders a `KubeAuthenticationConfig`
  document to `/system/config/kubernetes/kube-apiserver/authentication-config.yaml`
  (`{}` without one), inside the already-mounted config dir.
- Hence the live shape: that document **without `anonymous`** (kube-apiserver
  exits if the flag and the block are both set) plus
  `.cluster.apiServer.extraArgs.authentication-config` pointing at the file.
- Stage the document first and `talosctl read` the rendered file before adding
  the flag. Talos validates it only in the controller, not at apply/dry-run;
  if it fails there the file stays `{}` and the flag would crashloop the pod.
- Each config change restarts the static pod. `KubeAuthenticationConfig`
  `configuration` is replaced whole by a patch, never merged.
- `CONTRACT=v1.13.0` in `cluster.env` keeps the legacy layout; under a v1.14
  contract `talosctl validate` rejects every `.cluster.apiServer` patch. See
  `talos-rolling-upgrades`.
- After a migration to `KubeAPIServerConfig`, Talos passes the flag itself and
  enables probes, so the document must then restate the stock anonymous block
  (`/livez`, `/readyz`, `/healthz`).

## Reaching the issuer

- The issuer is `https://vault-proxy.catgirls.dev:8200/v1/identity/oidc`. That
  name is only an identity: it must match Vault's `identity/oidc/config` issuer
  and be a SAN of whatever serves it.
- Both clusters: `StaticHostConfig` (name `10.3.2.24`, sea1-vault-0) puts it
  in the node `/etc/hosts`, and `issuer.certificateAuthority` carries the
  pinned Vault certs from `nix/modules/vault-server/certs/` — a Vault cert or
  address change means re-rolling this patch first. Nodes resolve through
  public DNS, which only has the mTLS inlet, so this entry cannot be dropped.
- Direct apid (:50000) is unreachable from the desktop on both clusters; relay
  through a cilium pod on another control plane (`talos-rolling-upgrades`).
- fmt2 control-plane pods resolve through Talos host DNS, which serves that
  entry. sea1's resolve through 1.1.1.1 and only get the entry from the
  kubelet's copy of `/etc/hosts`, which is **stale until the kubelet
  restarts**: without `talosctl service kubelet restart` the authenticator
  logs `initializing plugin ... context deadline exceeded` forever and every
  vkube login is `Unauthorized`. Check the container's view with
  `talosctl read /proc/<apiserver pid>/root/etc/hosts`.
- Test one control plane at a time, not the VIP:
  `kubectl --server https://<node-ip>:6443 --tls-server-name kube.sea1.generalprogramming.org auth whoami`.

## Vault and JWKS

- Identity tokens: `sub` is the entity ID, `aud` the role's `client_id`.
  Template errors are logged and the token is still signed without custom
  claims; a missing alias renders `""`. kube-apiserver must reject both,
  hence the `claims.username` validation rule.
- JWKS lists only keys referenced by a role or mount. kube-apiserver caches
  the key list for the `Cache-Control` max-age Vault sent at fetch time (Vault
  has advertised 9 minutes to 10 hours) and does not refetch for an unknown
  `kid` before then. Daily rotation is safe: the next key is published a full period
  ahead. **Two manual rotations in a row, or recreating the key, strand an
  apiserver** (`failed to verify id token signature`) until its cache expires
  or it restarts. Create key and roles before enabling the authenticator.
- Issuer unreachable at start: the apiserver runs, retries every 10s, and only
  JWT auth fails (not in `/readyz`). Watch for
  `oidc authenticator: initializing plugin` in its log.
- Offline check of a config with the real k8s code: decode with
  `k8s.io/apiserver` install scheme, run `validation.ValidateAuthenticationConfiguration`,
  and drive `oidc.New` with a static `KeySet`.
