# vkube — kubectl via Vault identity tokens

`bin/vkube` gives kubectl short-lived credentials for fmt2 and sea1 without a
client key on disk. Your Vault token mints a 15-minute JWT from Vault's identity
token endpoint; kube-apiserver verifies it with a structured
`AuthenticationConfiguration` JWT authenticator. It mirrors `bin/vssh`.

**Status: prepared, not rolled out.** Until the rollout below is done, the
contexts it writes get `401 Unauthorized`.

```sh
vkube kubeconfig fmt2 admin        # writes context vkube-admin@fmt2
kubectl --context vkube-admin@fmt2 auth whoami
vkube status                       # cached tokens: user, groups, time left
vkube logout                       # drop the cache (or: vkube logout fmt2 admin)
```

Roles are `view` (the default) and `admin`. Break-glass is unchanged:
`talosctl kubeconfig` still issues a `system:masters` client certificate.

## How a request is authenticated

| Step | What happens |
| --- | --- |
| mint | `bao read identity/oidc/token/k8s-<cluster>-<role>` (policy `read`, no sudo) |
| claims | `sub` = entity ID, `aud` = `k8s-<cluster>`, `username` = LDAP alias name, `groups` = `["cluster-admin"]` or `["view"]` |
| verify | issuer `https://vault-proxy.catgirls.dev:8200/v1/identity/oidc`, audience must be this cluster's |
| map | user `vault:<username>`, groups `vault:<group>`, uid = `sub`; nothing may start with `system:` |
| authorize | ClusterRoleBindings `vkube:cluster-admin` and `vkube:view` |

The level comes from the Vault role, which a Vault policy gates
(`policy-vkube-admin.hcl`, `policy-vkube-view.hcl`). Vault group names are
deliberately not in `groups`: a binding on one would bypass that gate.

A token without an LDAP alias (approle, root) renders `username: ""`; Vault
still signs it, and the claim validation rule rejects it.

## Configuration

| Env | Default | Meaning |
| --- | --- | --- |
| `VKUBE_TALOS_DIR` | `infrastructure/talos` | `<cluster>/talconfig.yaml` (endpoint) and `<cluster>/kubernetes-ca.crt` |
| `VKUBE_KUBECONFIG` | first `$KUBECONFIG` entry, else `~/.kube/config` | file `vkube kubeconfig` edits |

Vault address and token are discovered like vssh. `vkube kubeconfig` also
records the current address as `VKUBE_VAULT_ADDR` in the exec env, used only
when neither `BAO_ADDR` nor `VAULT_ADDR` is set. Tokens are cached as
ExecCredentials under `$XDG_RUNTIME_DIR/vkube-$UID` (mode 600) and re-minted
under two minutes before expiry.

## Things that are not obvious

- **Talos 1.14 legacy path.** Both clusters still configure kube-apiserver
  through v1alpha1 `.cluster.apiServer`. On that path Talos passes
  `--anonymous-auth=false` and never `--authentication-config`, but it
  still renders a `KubeAuthenticationConfig` document to
  `/system/config/kubernetes/kube-apiserver/authentication-config.yaml`
  (otherwise `{}`). So the live change is that document plus an
  `extraArgs` entry pointing at the file, and the document must have **no
  `anonymous` block**: kube-apiserver refuses `--anonymous-auth` together
  with one.
- **talhelper cannot express that.** With `talosVersion: v1.14.6`, talhelper
  v3.1.17 emits multi-doc Kubernetes config and rejects any
  `.cluster.apiServer` patch. Today `talhelper genconfig` already fails on
  both talconfigs for unrelated patches, and the live configs have drifted
  from them, so the live change goes in with `talosctl patch`. The
  talconfig form (with the anonymous block restated) waits for that migration.
- **Name resolution.** The proxy's Let's Encrypt cert names only
  `vault-proxy.catgirls.dev`; public DNS points it at a holepunch-gated
  address. A `StaticHostConfig` maps it to 10.65.67.27. kubelet copies the
  host `/etc/hosts` into hostNetwork pods when a container starts, so the
  entry must land before or with the apiserver restart.
- **Trust.** No `certificateAuthority` is set: the kube-apiserver image's
  bundle validates the chain to ISRG Root X1, and pinning a root would break
  when Let's Encrypt changes chains.
- **JWKS cache.** kube-apiserver (go-oidc v2) refetches keys for an unknown
  `kid` only after Vault's `Cache-Control` max-age (hours) lapses. Vault
  pre-publishes the next key, so rotation is seamless, but **create the Vault
  key and roles before enabling the authenticator**, and restart the apiserver
  if the key is ever recreated.
- **Issuer unreachable or JWT broken.** The apiserver still starts and serves
  client-cert, service-account and bootstrap auth; only Vault tokens fail. A
  malformed config file is different: kube-apiserver exits and crashloops.
- **Issuer is global.** `identity/oidc/config` sets the issuer for every
  identity token and plugin identity token. The `default` OIDC provider has
  its own explicit issuer and is unaffected.

## Declarative pieces

| What | Where |
| --- | --- |
| Client and tests | `bin/vkube`, `bin/tests/test_vkube.py` |
| Cluster CAs (public) | `infrastructure/talos/{fmt2,sea1}/kubernetes-ca.crt` |
| Mint policies | `infrastructure/vault/policy-vkube-{admin,view}.hcl`, written by `setup.sh` |
| Issuer, key `vkube`, roles `k8s-<cluster>-<level>` | `infrastructure/vault/vkube-oidc.sh` |
| RBAC | `argocd/apps/infra/vkube-rbac` |
| apiserver authenticator | not in git yet (see above) |

The key signs RS256, rotates every 24h and keeps old public keys for 1h;
roles issue 15-minute tokens (Vault requires ttl <= verification_ttl). The
token cannot be revoked, so its TTL is the revocation window.

## Rollout (pending)

1. Vault: from `infrastructure/vault`, the two `vault policy write vkube-*`
   lines from `setup.sh`, then `sh vkube-oidc.sh`. Do not re-run all of
   `setup.sh`: nobody has checked its other writes against live.
2. RBAC: merge; Argo syncs `vkube-rbac` (inert without the authenticator).
3. One control plane: `talosctl patch mc --mode=no-reboot` with the stage
   document set, verify the rendered file, then the `extraArgs` patch. Test
   against that node's IP only; the endpoint balances across all three.
4. The other control planes one at a time, then sea1 the same way.

Roll back a node by deleting the `extraArgs` entry, then the documents. The
Talos API does not depend on kube-apiserver.
