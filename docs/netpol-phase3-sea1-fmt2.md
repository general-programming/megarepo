# Cilium network policy enforcement (sea1, fmt2)

Both clusters run `enable-policy: default` with `policy-audit-mode: false`:
endpoints some policy selects are enforced, everything else is default-allow.
hostNetwork pods are outside Cilium policy (`enable-host-firewall: false`); the
Talos ingress firewall (`infrastructure/talos/<cluster>/patches/all/*-fw-*.yaml`)
covers that half on both clusters. The stage names below are referenced from
`argocd/apps/infra/cilium/`.

## What remains

- **Stage 1, traffic graph.** `argocd/apps/infra/cilium/base/flow-collector.yaml`
  (`hubble-flow-collector`, both clusters) is collecting. Run it at least 7 days
  and enumerate CronJob and monthly flows by hand; delete it once the graph is
  in hand.
- **Stage 3, author.** Namespaces with running pod-networked workloads and no
  NetworkPolicy or CNP:
  - sea1: `clickhouse-operator`, `consul`, `core-vms`, `dma-vms`, `freeipa`,
    `freepbx`, `kubevirt`, `local-path-storage`, `loki`, `network-vpn`,
    `tailscale-operator`, `tmpim`, `vault`, `workpod`
  - fmt2: `consul`, `local-path-storage`, `metallb-system`, `tailscale-operator`,
    `vault`, `workpod`

  Order: leaf workloads (copy the `*-internet-only` CNPs), datastores, platform
  services, then `kube-system` and `argocd` last. Write new policy as CNP: only
  CNP/CCNP can use `cidrGroupRef`.
- **Stage 4, audit.** fmt2 first: `policyEnforcementMode: always`,
  `policyAuditMode: true`, then iterate on `hubble observe --verdict AUDIT` until
  only deliberate denies remain. Then sea1, which stops enforcing its existing
  policies while in audit mode, so keep that window short.
- **Stage 5, enforce.** `policyAuditMode: false`, fmt2 first, each cluster its
  own change, watched for an hour.

Recompute the uncovered list:

```sh
kubectl get pods -A -o json | jq -r '.items[]|select(.spec.hostNetwork!=true and .status.phase=="Running")|.metadata.namespace' | sort -u > /tmp/pn
kubectl get networkpolicy,cnp -A -o json | jq -r '.items[].metadata.namespace' | sort -u | comm -23 /tmp/pn -
```

## Why `always` + audit, not `default`

Under `default`, an endpoint no policy selects produces no verdicts at all, so
an audit window comes back clean and proves nothing about the namespaces still
to be written. `always` makes every endpoint default-deny, and audit mode
reports each would-be drop as `AUDIT` while forwarding it.

## Risks

- **ArgoCD is both casualty and repair tool.** Land argocd policies last, and
  check vkube kubectl and talosctl, which do not depend on ArgoCD, before and after.
- **Audit mode is trusted, not proven.** `cilium_drop_count_total` must stay flat
  through stage 4; a rise means revert.
- **DNS.** Keep `kube-system` unrestricted until the end and allow egress to
  kube-dns everywhere first. Pods with `dnsPolicy: Default` query the site
  resolver directly (znc on fmt2 uses 10.65.67.5), which a CIDR identity, not
  `world`, then matches.
- **Rare flows.** One lost Hubble event can erase a whole `src -> dst:port` tuple,
  which then fails open in stage 4 and closed in stage 5. Watch
  `hubble_lost_events_total` (ring buffer is 32767 on both).
- **Cross-cluster.** fmt2 reads sea1 through `vmselect-sea1-egress`; sea1 pushes
  to `vminsert-fmt2`. Land both sides of such a flow together.
- **Labels are identity.** A workload that changes labels falls out of its
  policy. After stage 5, alert on `cilium_policy_endpoint_enforcement_status`.

## Verification and rollback

- At `always`, enforced endpoints jump to every pod-networked endpoint; AUDIT
  verdicts trend to zero as policies land.
- After stage 5: ArgoCD reconciles, CoreDNS resolves from a restricted
  namespace, ceph is `HEALTH_OK`, fmt2 <-> sea1 metrics still flow.
- Stage 4 rolls back with `policyEnforcementMode: default`, stage 5 with
  `policyAuditMode: true`. Neither needs a reboot or pod recycle; never bundle a
  policy change with something that does.

## CiliumCIDRGroups

Named lists of *external* CIDRs referenced from CNP/CCNP, so an address list is
written once. Shared vocabulary (`rfc1918`, `link-local-metadata`, `bogons`) is
in `argocd/apps/infra/cilium/base/cidr-groups.yaml`; node, load-balancer and
ceph-host groups are per cluster (`sea1/`, `fmt2/cidr-groups.yaml`). A group is
inert until a policy references it.

- They are **cluster-scoped**, visible to policies in every namespace.
- Only CNP and CCNP can reference them. Native `networking.k8s.io/v1`
  NetworkPolicy has only `ipBlock.cidr`; convert it to a CNP first.

```yaml
toCIDRSet:
  - cidrGroupRef: rfc1918
# or by label, which picks up new groups without editing the policy:
toCIDRSet:
  - cidrGroupSelector:
      matchLabels:
        sea1.cidr/class: private
```

**What a CIDR selector does not match:** Cilium is identity-based, so a CIDR
only matches a peer with a CIDR identity. Pods (`10.244.0.0/16`,
`fd40:10:244::/56`) have their own identity, ClusterIPs (`10.96.0.0/12`,
`fd40:10:96::/108`) are DNATed before policy runs, and nodes carry
host/remote-node identity. Use `toEndpoints` for in-cluster peers and
`toEntities: [host, remote-node]` for nodes.
