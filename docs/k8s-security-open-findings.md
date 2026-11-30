# Kubernetes security: open findings (sea1, fmt2)

What remains open from the cluster security review. Already in place on both
clusters: anonymous auth off, etcd encryption at rest, LUKS2 system disks,
`NodeRestriction`, `cluster-admin` bound only to `system:masters`, an explicit
PSA level on every namespace but `kube-system` (Talos exempts it), the Talos
ingress firewall, VSO on `https://10.65.67.27:8200`, and the trimmed audit
policy in `infrastructure/talos/<cluster>/patches/controlplane/02-audit-policy.yaml`.
Network policy is tracked in `docs/netpol-phase3-sea1-fmt2.md`.

## Audit log is written, then lost

kube-apiserver writes `/var/log/audit/kube/kube-apiserver.log` (10 x 100 MB) on
each control plane's ephemeral partition and nothing collects it, so a
reinstall or rotation erases the only record of what a credential did.

Talos' stock policy (`rules: [{level: Metadata}]`, both stages) measured
7.3 GB/day on sea1, with the busiest node holding about six hours. Composition
over 14000 sampled events, which the trimmed policy is built from:

| Events | Share |
| --- | --- |
| `RequestReceived` (duplicate of every request) | 47.8% |
| `leases` (leader election) | 18.6% |
| `system:nodes` + `system:apiserver` reads | 7.3% |
| `argocd-application-controller` on `applications` | 5.2% |
| everything else | ~21% |

The trimmed policy keeps 16.8% (~1.2 GB/day on sea1) and drops no event that
touches secrets, RBAC or exec/attach. To do:

- Alloy (`argocd/apps/infra/promtail`, a DaemonSet on both clusters): mount
  `/var/log` on control planes, add `local.file_match` + `loki.source.file` for
  `/var/log/audit/kube/*.log`, and a `loki.process` JSON stage that labels
  `user.username`, `verb`, `objectRef.resource` and `responseStatus.code`.
  Give the stream its own retention.
- Alerts: `create` on `clusterrolebindings`; any `escalate`/`bind`/`impersonate`;
  `pods/exec` and `pods/attach`; `get`/`list` on `secrets` outside the known
  controllers; anything from `system:anonymous` (should be zero).
- Done when `{job="kube-audit"}` returns events from all six control planes and
  a throwaway ClusterRoleBinding fires the alert.

## Privileged sysctl init containers (sea1)

The six `mastodon-elasticsearch-{master,data}` pods each run a privileged
`sysctl` init container (`vm.max_map_count=262144`, `fs.file-max=65536`), one
reason `mastodon-coolmathgames` is PSA `privileged`. Set both in
`machine.sysctls` in a sea1 `patches/all/` patch, then `sysctlImage.enabled: false`
in the Elasticsearch values. Check:
`kubectl -n mastodon-coolmathgames get pods -o json | jq '[.items[].spec.initContainers[]?|select(.securityContext.privileged==true)]|length'`
returns 0.

## Mutable image tags

Digest-pinned: 10 of 113 unique images on sea1, 8 of 68 on fmt2. Running on
moving tags: `library/debian:latest`, `docker.io/clickhouse/clickhouse-keeper:latest`,
`lscr.io/linuxserver/deluge:latest`, `matrixdotorg/synapse:latest`,
`crazymax/rrdcached:edge`, `ghcr.io/volcengine/openviking:latest`,
`ghcr.io/general-programming/megarepo/{librenms,coder-nix-workspace}:latest`
(sea1) and `ghcr.io/zhaofengli/attic:latest` (fmt2). `renovate.json` sets no
`pinDigests`. Pin `repo:tag@sha256:...` and let Renovate raise the bumps,
first-party `general-programming` images and base images first.

## ServiceAccount tokens mounted by default

211 of 301 pods on sea1 and 173 of 198 on fmt2 mount a token, mostly
workloads that never call the API. Set `automountServiceAccountToken: false` on
each application namespace's `default` ServiceAccount and re-enable it per
workload that needs it.

## ArgoCD's default role is `readonly`

`argocd/argocd/base/rbac.yaml` sets `policy.default: role:readonly`: any
Authentik login that reaches ArgoCD reads every Application and its rendered
manifests on both clusters. Confirm the Authentik application only admits the
intended users and say so in that file, or set `policy.default: ""` with
explicit group grants.

## `znc-external` is raw L4 on the public IP (fmt2)

`znc/znc-external` (16969/TCP) shares `79.110.170.65` with Traefik, with no
Traefik or Cloudflare in front; ZNC's own TLS and password are the whole
control. CNP `znc-internet-only` scopes its egress, and its ingress is open by
design. Remaining: confirm 16969 serves TLS only, and record the exposure as a
decision next to `argocd/apps/erin-apps/znc/fmt2/service.yaml`.

## Vault reviewer JWT never expires

`argocd/apps/infra/vault/base/vault-auth.yaml` mints a
`kubernetes.io/service-account-token` Secret for `vault-auth`, bound to
`system:auth-delegator`, and both mounts (`auth/kubernetes`,
`auth/kubernetes-sea1`) use it (`token_reviewer_jwt_set: true`). Without a
reviewer JWT Vault reviews each login JWT with itself, so:

1. Bind `system:auth-delegator` to the ServiceAccounts that log in (`vso-auth`).
2. Rewrite the fmt2 mount config without `token_reviewer_jwt`, check every
   VaultStaticSecret still syncs, then sea1. `infrastructure/vault/k8s-auth-config.sh`
   always sends a reviewer JWT and checks for one; it needs a mode for this.
3. Delete the Secret from `vault-auth.yaml`.

Trade-off: TokenReview rights move from one dedicated SA to every SA that logs in.

## Certificate expiry is not monitored

No probe in the repo watches either of these:

- the Let's Encrypt certificate on `10.65.67.27:8200`, which VSO on both
  clusters, the vkube OIDC issuer and sops all depend on;
- the Talos client certificates in `infrastructure/talos/<cluster>/clusterconfig/talosconfig`
  (valid one year from rendering).

## Later: an admission policy engine

Nothing enforces registry, tag or privilege rules beyond PSA. Add Kyverno or
Gatekeeper only after network policy reaches enforcement, so its rules lock in
what PSA and the policies already hold instead of competing with them.
