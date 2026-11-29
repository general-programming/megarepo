# sea1 IPv6 Service CIDR: `d40:10:96::/108` → `fd40:10:96::/108`

**Status:** steps 1 to 5 ran on 2026-11-29; sea1 is on `fd40:10:96::/108`. Steps 6 and 7
(drop `kube-dns-legacy-v6`, then `sea1-next`) wait until no pod predates that day's kubelet
restarts, which the next rolling upgrade takes care of.

The second `serviceSubnets` entry on sea1 is `d40:10:96::/108`, i.e. `0d40:10:96::/108`:
not ULA, unlike the pod range `fd40:10:244::/56`. This is the live value, not
only a repo typo. This doc gives the live state, what the typo actually costs,
and a migration that never changes a v4 ClusterIP.

## Live state (read 2026-11-29)

| Thing | Value |
|---|---|
| Versions | Talos v1.14.6, Kubernetes v1.37.2, Cilium 1.20.5 |
| Talos `cluster.network.serviceSubnets`, all 3 nodes | `10.96.0.0/12`, `d40:10:96::/108` |
| kube-apiserver and kube-controller-manager `--service-cluster-ip-range` (all 3) | `10.96.0.0/12,d40:10:96::/108` |
| kube-controller-manager | `--cluster-cidr=10.244.0.0/16,fd40:10:244::/56`, masks /24 and /64 |
| ServiceCIDR objects | only `kubernetes`: `[10.96.0.0/12, d40:10:96::/108]`, Ready |
| IPAddress objects | 140, of which 6 are IPv6 |
| `default/kubernetes` Service | `10.96.0.1`, SingleStack IPv4 (unaffected) |
| kubelet `clusterDNS`, all 3 nodes | `10.96.0.10`, `d40:10:96::a`. Pod `resolv.conf` lists both |
| apiserver cert IP SANs | include `d40:10:96::1` (Talos: first IP of each service CIDR) |
| Talos ingress firewall | auto-allows source `d40:10:96::/108` (generated from serviceSubnets) |
| Node routes | nothing for `d40::`; v6 default `::/0` via `2602:fa6d:10:ffff::1` |
| Cilium | no service-range option set, no CNP/CCNP/CiliumCIDRGroup/`toServices` names either range |
| Repo | `talconfig.yaml:856` and `talos-ingress-firewall` skill say `d40`. `docs/netpol-phase3-sea1-fmt2.md` already says `fd40` (wrong today) |
| fmt2 | IPv4 only: `10.96.0.0/12` on all 8 nodes, in the flags and in its ServiceCIDR. The staged dual-stack plan there is `fd00:cafe:cafe:2::/108` |

Services with an IPv6 ClusterIP (172 Services in total; 36 are headless, so no IP):

| Service | Policy / families | IPv6 primary? | Managed by |
|---|---|---|---|
| `kube-system/kube-dns` | RequireDualStack v4,v6 (`d40:10:96::a`) | no | Talos bootstrap manifest |
| `kubevirt/virt-template-api-service` | PreferDualStack v4,v6 | no | virt-operator |
| `kubevirt/virt-template-controller-manager-metrics-service` | PreferDualStack v4,v6 | no | virt-operator |
| `kubevirt/virt-template-webhook-service` | PreferDualStack v4,v6 | no | virt-operator |
| `argocd/argocd-server-lb` | SingleStack IPv6 | **yes** | Argo `argocd` (manifest pins `[IPv6]`) |
| `traefik/traefik-helm` | SingleStack IPv6 | **yes** | Argo `traefik-helm` (values do **not** pin a family) |

`traefik-helm` is the cloudflared tunnel origin (`cloudflared.yaml`: `https://traefik-helm:443`
and the ghostunnel `--target`). Nothing in the repo or in live Ingress/IngressRoute objects
points at `argocd-server-lb`. It looks vestigial.

## Cost of leaving it

- `0d40::/16` lies in `0800::/5`, "Reserved by IETF" in the IANA IPv6 address-space
  registry, and IANA unicast assignments are limited to `2000::/3`. Nothing real is
  addressable there, so no live destination is shadowed.
- Traffic to an *allocated* ClusterIP is translated in BPF on the client node and never
  leaves with a `d40` destination. Traffic to an *unallocated* address in the range has
  no Cilium frontend and no route, so it is masqueraded and sent to the upstream router.
  That is identical for `fd40:10:96::/108`. The fix does not change it. This is inferred
  from config and routes, not traced (no exec). The upstream router and the VyOS guests'
  routing tables are not in the repo, so whether they drop `0d40::` is unverified.
- Address classification differs: Go's `net.IP.IsPrivate` is false for `d40:10:96::a`
  and true for `fd40:10:96::a` (checked with go1.27.4). That only matters to code that
  allows or denies by *destination* privateness. None was found. Cilium CIDR policy never
  sees ClusterIPs (DNAT runs before policy).
- The host-firewall auto-allow gives the same exposure either way: a spoofed source
  never gets a reply routed back.
- What it really costs is confusion: the repo docs disagree with each other, and the value gets copied.

Verdict: hygiene, with no functional or security defect found. The migration costs
three control-plane config rolls, a few seconds of public-ingress blip, and a
temporary legacy DNS Service. A good time to do it is right before a rolling
upgrade, which recreates every pod (see step 6).

## Mechanics this plan relies on

- The v6 range in `ServiceCIDR kubernetes` cannot be edited. The apiserver only creates
  that object, or upgrades it from single to dual stack. When it differs from the flags,
  the apiserver emits `KubernetesDefaultServiceCIDRInconsistent` and leaves it alone.
  If the object is missing, every apiserver recreates it from its own flags (10 s loop).
- Allocation uses ServiceCIDR objects only (`DisableAllocatorDualWrite` is GA and locked
  on since 1.35). An unpinned IP comes from *any* Ready ServiceCIDR of that family, in
  map order, so it is effectively random. A ServiceCIDR that is being deleted allocates
  nothing. Its finalizer holds until no IPAddress is covered by it alone, then 10 s grace.
  Overlapping ServiceCIDRs are allowed.
- `clusterIPs[0]` and `ipFamilies[0]` are immutable. The secondary family can be dropped
  (policy `SingleStack`) and re-added (`RequireDualStack`/`PreferDualStack`). A named
  secondary IP is honoured on re-add. So a v4-primary Service is renumbered with no v4
  change, and a v6-primary one must be recreated.
- Talos applies `cluster.network` without a reboot. It re-renders the apiserver and KCM
  static pods, regenerates the apiserver cert SANs, recomputes kubelet `clusterDNS`
  (the 10th IP of each range, so `fd40:10:96::a`), restarts the kubelet and regenerates
  the firewall chain. Its manifest controller only *creates* missing objects, so it
  never re-IPs `kube-dns`.
- Cilium needs no change. It learns ClusterIPs from Service objects, and
  `ipv6-service-range` (unset, `auto`) only adds route prefixes when set.

## Plan

Do steps 1 to 5 in one window. Do not run `talosctl upgrade-k8s` between step 2 and the
end of step 3: it server-side applies `kube-dns` with the clusterIPs from the current
config, and those are immutable. Back up `kubectl get svc,servicecidr,ipaddress -A -o yaml`
outside git first.

### 1. Bridge ServiceCIDR (no disruption)

```yaml
apiVersion: networking.k8s.io/v1
kind: ServiceCIDR
metadata:
  name: sea1-next
spec:
  cidrs: [10.96.0.0/12, fd40:10:96::/108]
```

`kubectl apply` it by hand: it is transient, so keep it out of Argo. `--dry-run=server`
already passes. Verify that `sea1-next` is Ready. From here until step 4, an unpinned new
v6 IP may land in either range, so step 5 re-lists. Roll back by deleting the object.

Canary: create a throwaway `ipFamilyPolicy: SingleStack, ipFamilies: [IPv6],
clusterIP: fd40:10:96::ffff` Service in front of a test pod, then curl it over v6 from
another pod on each node. Delete it afterwards. Before this step the same create is
rejected ("not in the valid range"), which was verified with a server dry-run.

### 2. kube-dns, pinned (no v4 change)

```sh
kubectl -n kube-system patch svc kube-dns --type=merge -p \
  '{"spec":{"ipFamilyPolicy":"SingleStack","ipFamilies":["IPv4"],"clusterIPs":["10.96.0.10"]}}'
kubectl apply -f kube-dns-legacy-v6.yaml   # SingleStack IPv6, clusterIP d40:10:96::a, selector k8s-app: kube-dns, ports 53/udp+tcp
kubectl -n kube-system patch svc kube-dns --type=merge -p \
  '{"spec":{"ipFamilyPolicy":"RequireDualStack","ipFamilies":["IPv4","IPv6"],"clusterIPs":["10.96.0.10","fd40:10:96::a"]}}'
```

- Pin `::a`: it is what Talos renders for the new range, so a later `upgrade-k8s` finds no diff.
- The legacy Service keeps every existing pod's second nameserver answering. A kubelet
  writes `resolv.conf` only at sandbox creation.
- Disruption: `d40:10:96::a` has no frontend for the seconds between the first patch and
  the apply. `10.96.0.10` is untouched, and pods ask it first (glibc) or in parallel (musl).
- Verify: the IPAddress objects `fd40:10:96::a` → kube-dns and `d40:10:96::a` →
  kube-dns-legacy-v6, and `dig @<each v6 IP> kubernetes.default.svc.cluster.local`
  from a pod.
- Rollback: delete the legacy Service, then downgrade and re-add with `d40:10:96::a`
  (that range is still Ready).

### 3. Talos, one control plane at a time

`svc-subnet.yaml` (strategic merge; the list is `merge:"replace"`):

```yaml
cluster:
  network:
    serviceSubnets: [10.96.0.0/12, fd40:10:96::/108]
```

`talosctl -n <ip> patch mc --dry-run -p @svc-subnet.yaml`: on 10.3.2.10 the diff is exactly
the one line. Then apply with `--mode=no-reboot`. Move any talosctl or port-forward anchor
off the node first: its kubelet restarts (see `talos-rolling-upgrades`).

- Verify per node: the static-pod flags, `talosctl read /etc/kubernetes/kubelet.yaml`
  (`clusterDNS`), `talosctl get nftableschains -o yaml | grep fd40:10:96`, and that the node
  and its apiserver are Ready. After the first node, `servicecidr/kubernetes` gets the
  Inconsistent event. That is expected until step 6.
- Disruption: that node's apiserver restarts (KubePrism uses the other two), the KCM
  leader may fail over, and exec, logs and port-forward streams through the node drop.
  No pods restart.
- Rollback: apply the same patch with `d40:10:96::/108`.
- Commit `talconfig.yaml:856` → `fd40:10:96::/108`. `talhelper validate talconfig` passes
  on the edited copy.

### 4. Retire the old default (no disruption)

All three apiservers must already run the new flags. When the object finally goes, each
apiserver recreates `kubernetes` from its own flags.

```sh
kubectl delete servicecidr kubernetes --wait=false
```

Expect Terminating, with `Ready=False` and reason `Terminating`. The d40 IPAddresses
hold it. From now on new v6 IPs come only from `sea1-next`. There is no undelete:
to revert, create a ServiceCIDR `[d40:10:96::/108]` so that the object can finish
deleting, and restore the old flags (step 3 rollback). The apiservers then recreate
the old default.

### 5. Renumber the rest

- **virt-template-\*** (3, v4 primary): the same two patches as kube-dns, without a pinned
  IP, and with `PreferDualStack` on the way back. virt-operator reconciles to
  PreferDualStack, so it lands in the new range even if it races you. The v4 VIP
  (the one webhook calls use) never changes. No v6 consumers are known.
- **argocd-server-lb** (v6 primary): delete it, then let Argo self-heal or run
  `argocd app sync argocd --resource :Service:argocd-server-lb`. No consumers are known.
  Decision: drop it from `argocd/argocd` instead.
- **traefik-helm** (v6 primary; this is the public tunnel origin): settle its family in
  `argocd/apps/infra/traefik/sea1/application.yaml` under `service.spec` first. A plain
  recreate yields SingleStack **IPv4**, because the values set no family.
  - Keep IPv6: pin `ipFamilyPolicy: SingleStack`, `ipFamilies: [IPv6]`. This is a no-op sync
    now, so commit it before the recreate.
  - Or `PreferDualStack` (v4 primary): any future v6 renumber needs no recreate. Argo can't
    sync this onto the live object (immutable `ipFamilies[0]`), so recreate first and
    commit right after.

  Recreate in one call so the gap is a single API round trip. Don't wait on
  self-heal (this app uses client-side apply):
  ```sh
  kubectl -n traefik get svc traefik-helm -o json \
    | jq 'del(.metadata.resourceVersion,.metadata.uid,.metadata.creationTimestamp,.spec.clusterIP,.spec.clusterIPs,.status)' \
    | jq '.spec.ipFamilyPolicy="SingleStack" | .spec.ipFamilies=["IPv6"]' \
    | kubectl replace --force -f -
  ```
  Disruption: seconds. Keepalive connections from cloudflared and ghostunnel to the old VIP
  break (its frontend goes), so expect a few 502s. Do it at a quiet time.
- Re-list: `kubectl get ipaddress | grep '^d40:'` must show only `d40:10:96::a`. Treat any
  extra IPs (allocated during steps 1-4) the same way.

### 6. Drop the legacy DNS IP, after every pod is recreated

A pod keeps `nameserver d40:10:96::a` until it is recreated. Once the VIP is gone, musl
pods would send their parallel v6 queries out to the upstream router. So wait for the next
rolling upgrade, which drains every node and moves every KubeVirt guest. Or check that no
pod predates its node's step-3 kubelet restart. Then:

```sh
kubectl -n kube-system delete svc kube-dns-legacy-v6
```

The finalizer on the old default releases, and after 10 s grace the object is gone. The
apiservers recreate `kubernetes` as `[10.96.0.0/12, fd40:10:96::/108]` within 10 s. Verify
that it is Ready and that no new Inconsistent event appears.

### 7. Remove the bridge

`kubectl delete servicecidr sea1-next`. It sits inside the new default, so it goes after
the 10 s grace. End state: only `kubernetes`, and `kubectl get ipaddress | grep -c '^d40'` is 0.

## Repo changes (one PR, after steps 3 and 5)

- `infrastructure/talos/sea1/talconfig.yaml:856` → `fd40:10:96::/108`
- `.claude/skills/talos-ingress-firewall/SKILL.md:23`: the generated-chain example
- `argocd/apps/infra/traefik/sea1/application.yaml`: the pinned family
- `docs/fmt2-talos-k8s-update.md:82`: the warning is resolved
- Unrelated drift found on the way: the fmt2 `talconfig.yaml` comment says its workers carry
  the old /64 pair. All 8 fmt2 nodes are v4-only.

## Sources

Primary, at the versions in use:

- kubernetes v1.37.2: `pkg/controlplane/controller/defaultservicecidr`,
  `pkg/controller/servicecidrs`, `pkg/registry/core/service/ipallocator/cidrallocator.go`,
  `pkg/registry/core/service/storage/alloc.go`, `pkg/apis/core/validation`
  (`validateUpgradeDowngradeClusterIPs`), `pkg/features/kube_features.go`.
  Also KEP-1880 (default-range replacement procedure) and the website pages
  `extend-service-ip-ranges` and `dual-stack`.
- Talos v1.14.6: `pkg/machinery/resources/k8s/k8s.go` (`DNSServiceAddrs`, `APIServerServiceAddrs`),
  `controllers/k8s/{control_plane,kubelet_config,manifest_apply}.go`, `k8stemplates/coredns.go`,
  `controllers/network/nftables_chain_config.go`, and the v1.14 "Editing machine configuration" docs.
- Cilium v1.20.5: `pkg/datapath/orchestrator/localnodeconfig.go`, `pkg/option/config.go`.
- IANA IPv6 Address Space registry.

Not verified: the upstream router's and the VyOS guests' handling of `0d40::`; the actual
packet path to an unallocated range address; whether musl clients use the v6 nameserver
in practice.
