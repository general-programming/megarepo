# vkube — kubectl via Vault identity tokens

`bin/vkube` gives kubectl short-lived credentials for fmt2 and sea1 without a
client key on disk. Your Vault token mints a 15-minute JWT from Vault's identity
token endpoint; kube-apiserver verifies it with a structured
`AuthenticationConfiguration` JWT authenticator. It mirrors `bin/vssh`.

**Status: live on all six control planes of fmt2 and sea1.** The client-cert
kubeconfig from `talosctl kubeconfig` still works and stays the break-glass.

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
| `VKUBE_TALOS_DIR` | `infrastructure/talos` | `<cluster>/cluster.env` (`ENDPOINT=`) and `<cluster>/kubernetes-ca.crt` |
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
- **The repo carries the legacy form.** Both clusters render with config
  contract v1.13 (`CONTRACT=v1.13.0` in `cluster.env`), which keeps the legacy
  layout, so `patches/controlplane/04-vkube.yaml` is exactly the live
  shape. Only after a move to `KubeAPIServerConfig` does it need the anonymous
  block restated and the `extraArgs` entry dropped (Talos denies it there).
- **Name resolution.** The issuer name is an identity, not a route. A
  `StaticHostConfig` maps it to the Vault node the cluster should ask:
  10.3.2.24 (sea1-vault-0) on sea1, 10.65.67.27 (the proxy) on fmt2. kubelet
  copies the host `/etc/hosts` into hostNetwork pods when a container starts,
  so the entry must land before or with the apiserver restart.
- **Trust.** sea1 sets `certificateAuthority` to the pinned Vault certs in
  `nix/modules/vault-server/certs/`; replacing a Vault cert means rolling the
  patch with both certs first. fmt2 sets none: the kube-apiserver image's
  bundle validates the proxy's Let's Encrypt chain.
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
| apiserver authenticator | `infrastructure/talos/{fmt2,sea1}/patches/controlplane/04-vkube.yaml`; rollout steps in `infrastructure/talos/vkube/` |

The key signs RS256, rotates every 24h and keeps old public keys for 1h;
roles issue 15-minute tokens (Vault requires ttl <= verification_ttl). The
token cannot be revoked, so its TTL is the revocation window.

## Adding it to a control plane

The end state is in each cluster's `04-vkube.yaml`; a new control plane gets it in two
steps from `infrastructure/talos/vkube/` so the file is checked before the flag.

1. Vault and RBAC exist already (`infrastructure/vault/vkube-oidc.sh`,
   `argocd/apps/infra/vkube-rbac`).
2. `talosctl patch mc --mode=no-reboot -p @<cluster>-stage.yaml`, then check
   that `/system/config/kubernetes/kube-apiserver/authentication-config.yaml`
   has the authenticator and `/etc/hosts` has the Vault name.
3. **sea1 only:** move the node's guests off and `talosctl service kubelet
   restart`. Its control-plane pods resolve names through 1.1.1.1, so they
   depend on the kubelet's copy of `/etc/hosts`, which is only read at start.
   fmt2 pods resolve through Talos host DNS and skip this step.
4. `talosctl patch mc --mode=no-reboot -p @enable.yaml`. Test against that
   node's IP; the endpoint balances across all three.

Roll back with `rollback-enable.yaml`, then `rollback-stage.yaml`. The Talos
API does not depend on kube-apiserver.
