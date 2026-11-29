---
name: vkube
description: Vault-gated kubectl for fmt2 and sea1 — bin/vkube mints Vault identity tokens that kube-apiserver verifies with a structured JWT authenticator. Use when wiring, debugging or extending vkube access, changing kube-apiserver authentication on these Talos clusters, or touching the Vault identity OIDC issuer, key or roles.
---

# vkube

Design, file map and the per-node steps: `docs/vkube.md`. Live on every
control plane of both clusters. End state: the vkube patch in each
`talconfig.yaml` `controlPlane.patches`; staged rollout and rollback patches:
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
- talconfig pins talhelper to contract v1.13 (legacy layout); with
  `talosVersion: v1.14.x` talhelper v3.1.17 emits multi-doc Kubernetes config
  and rejects every `.cluster.apiServer` patch. See `talos-rolling-upgrades`.
- After a migration to `KubeAPIServerConfig`, Talos passes the flag itself and
  enables probes, so the document must then restate the stock anonymous block
  (`/livez`, `/readyz`, `/healthz`).

## Reaching the issuer

- The issuer is `https://vault-proxy.catgirls.dev:8200/v1/identity/oidc`. The
  LE cert names only that host; public DNS points it at a holepunch-gated IP.
- `StaticHostConfig` (name `10.65.67.27`) puts it in the node `/etc/hosts`.
  fmt2 control-plane pods resolve through Talos host DNS, which serves that
  entry. sea1's resolve through 1.1.1.1 and only get the entry from the
  kubelet's copy of `/etc/hosts`, which is **stale until the kubelet
  restarts**: without `talosctl service kubelet restart` the authenticator
  logs `initializing plugin ... context deadline exceeded` forever and every
  vkube login is `Unauthorized`. Check the container's view with
  `talosctl read /proc/<apiserver pid>/root/etc/hosts`.
- No `certificateAuthority`: the kube-apiserver v1.37.2 image bundle verifies
  the chain (leaf, YR2, Root YR cross-signed by ISRG Root X1).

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
