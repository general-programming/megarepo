---
name: talos-rolling-upgrades
description: Upgrade the fmt2 and sea1 Talos clusters while preserving live configuration, Ceph availability, and KubeVirt guest continuity.
---

# Rolling Talos and Kubernetes upgrades

Commit version targets in `infrastructure/talos/<cluster>/talconfig.yaml`, but
not in `talosVersion`/`kubernetesVersion`: those pin talhelper's config
contract (v1.13, the legacy layout both clusters run). Talos is the tag in
`imageFactory.installerURLTmpl`; Kubernetes is the image pins in the "Running
Kubernetes version" patches. `talhelper gencommand upgrade-k8s` and `genurl`
use the anchors, so they name older versions: pass `--to` yourself.
Check current upstream compatibility for Talos, Kubernetes, Cilium and KubeVirt;
latest stable versions need not have overlapping tested support.

Never set `talosVersion: v1.14.x` under talhelper v3.1.17 (archived, built on
Talos machinery v1.14.0-alpha.2). It emits the multi-doc Kubernetes layout whose
`KubeEtcdEncryptionConfig` names the secretbox key `key1`; live data is under
`key2`, so applying it makes every Secret unreadable (fixed upstream in
siderolabs/talos 570fe34f0, after alpha.2). It also drops the apiserver
`certExtraSANs` and adds `FilesystemTrimConfig`.

No-op proof without sops: copy the live secret fields into a generated config
and `apply-config --dry-run` it. The diff is document-order sensitive; a
reorder alone is not a content change.

## Reachability and backups

Direct Talos port 50000 may be unreachable from the desktop even when the
Kubernetes API works. A hostNetwork Cilium pod provides a management path:

```sh
kubectl --kubeconfig "$kc" -n kube-system port-forward pod/<cilium-on-safe-control-plane> 15000:50000
talosctl --talosconfig "$tc" -e 127.0.0.1:15000 -n <node-ip> version
```

With no valid kubeconfig, relay apid through a PVE host instead. The vssh CA
role forbids ssh forwarding, so relay per connection, then mint a kubeconfig
with `talosctl kubeconfig`:

```sh
socat TCP-LISTEN:15044,bind=127.0.0.1,fork,reuseaddr \
  EXEC:"vssh localadmin@10.65.67.100 -o BatchMode=yes nc 10.65.67.44 50000"
```

fmt2-hv-14-07-52-100 is 10.65.67.100; its DNS record (10.65.57.100) is wrong.
That host reaches both fmt2 and sea1 apid.

The endpoint can proxy to other nodes. Switch its anchor before rebooting that
host **or restarting its kubelet**: exec/port-forward streams use the kubelet
even when the hostNetwork container stays running. Tailscale connector eviction
can also reset these connections; reconnect and inspect state before retrying.

Save an etcd snapshot, live machine configs, extensions, nodes, PDBs, PVs and VMI
identities outside git. MachineConfig `spec` is a secret-bearing YAML **string**,
not a mapping. Select resource ID `v1alpha1`; newer clients may also return
`persistent`. Never print the raw configuration or a dry-run's entire output.
Use private files and inspect only the needed fields.

## OS roll

Preserve the committed factory schematic and secure-boot installer variant.
sea1's live schematic may differ from the install schematic because the boot
ISO added `talos.config=metal-iso`; compare customizations before replacing it.
Pre-pull the chosen installer to every node.

Patch only `machine.install.image` with `--mode=no-reboot`, dry-run first, and
use a strategic merge patch file (`-p @patch.yaml`): JSON6902 patches are
rejected on multi-document configs, and the error is easy to grep away. Then
compare parsed live configuration against the backup allowing only that field.
Do not regenerate and apply full configs with an older talhelper: it has dropped
network fields before. Upgrade one node at a time with a matching talosctl.

- Cordon the node. Move CNPG primaries to Ready replicas on other hosts with
  `kubectl cnpg promote` (not in the devenv: `nix build nixpkgs#kubectl-cnpg`), then wait for the cluster's full replica count.
- On sea1, explicitly live-migrate all guests off the source and verify their
  original UIDs, service health and BGP state; see `../kubevirt-vms/SKILL.md`.
  Cordon every not-yet-upgraded node first so guests land on an upgraded one
  and move once. `barf status <vpn guests>` (uptime continuous, config
  consistent) works without the ssh agent that `barf device ssh` needs.
- sea1's `br0` takes the lowest MAC among its ports, so guests joining or
  leaving change the node's MAC. The IPv6 router can keep the old one: the
  node then reaches the LAN but nothing beyond it, over v6 only, which takes
  down anything v6-only such as the cloudflared tunnel. After moving guests,
  test v6 egress from each node; recover with
  `ip -6 neigh del 2602:fa6d:10:ffff::1 dev br0` in that node's cilium-agent
  container. `ndisc_notify`/`arp_notify` are set to announce the change.
- `kubectl drain` refuses bare pods; save the manifest and delete them first.
  CNPG switches primaries off a cordoned node by itself within a minute.
- Set and verify Ceph `noout` before draining an OSD host. Do not bypass PDBs.
  Singleton ClickHouse/Keeper budgets can prohibit all voluntary disruption;
  resolve that maintenance policy deliberately rather than forcing the drain.
- Before draining the node that holds the argocd redis-ha master, run
  `redis-cli -p 26379 sentinel failover argocd` in a sentinel container.
  Evicting the master leaves sentinel at NOGOODSLAVE with replicas pointing at
  a dead address; the only recovery is deleting all three server pods at once.
- Drain normally, run `talosctl upgrade`, and verify the expected OS, Ready and
  schedulable state. Wait for every Deployment, StatefulSet and DaemonSet.
  The upgrade uncordons the node itself once it is Ready.
  Match `node/<name> drained` exactly; a failed drain also prints "drained".
- `talosctl upgrade` can exit 0 after a reboot that installed nothing (seen
  when the event stream dropped). Trust `talosctl version`, not the exit code,
  and rerun the upgrade if the tag did not change. A schematic-only change
  keeps the tag: check the `schematic` row of `talosctl get extensions`.
- On sea1, draining one node lands ~100 pods on the other two at once. Watch
  those nodes: if multus is OOM-killed, CNI ADDs hang, the kubelet reports
  "container runtime is down" and NoExecute eviction starts 5 minutes later.
  Recover by deleting the Pending pods on that node and restarting its
  kube-multus container with `talosctl restart --namespace cri <id>`.
- On fmt2, a reboot makes metallb recreate its FRRConfigurations through the
  hostNetwork frr-k8s webhook (TCP 19443). After each node check
  `kubectl -n metallb-system get frrconfigurations` lists every node and that
  https://79.110.170.65 answers; an empty list means every VIP is withdrawn.
- Require etcd quorum and Ceph recovery before the next node. sea1 has 21 OSDs,
  three mons and 314 PGs at this writing. Remove `noout` after all PGs are
  active+clean (scrubbing variants count) and require HEALTH_OK; leave maintenance stopped if recovery fails.

## Ceph CLI inside Rook mgr

The default admin keyring path may not exist. Read-only commands can use
`--name mgr.a --keyring /etc/ceph/keyring-store/keyring` with the pod's
`ROOK_CEPH_MON_HOST`. For admin maintenance, stream the
`ceph/rook-ceph-admin-keyring` secret into a mode-600 temporary file in a Ready
mgr pod, remove it with a shell trap, and **unset CEPH_ARGS** before invoking
`ceph --name client.admin --keyring <file> --mon-host "$ROOK_CEPH_MON_HOST"`.
Inherited CEPH_ARGS can override the supplied identity and cause auth failures.
Never put the key in command arguments or print it.

## Kubernetes roll

Review `talosctl upgrade-k8s --dry-run --to <version>`, including bootstrap
manifest diffs. Run it with `--upgrade-kubelet=false --with-docs=false
--with-examples=false` (kubelets go per host, below; the docs flags rewrite
every machine config). It is also the way to bump CoreDNS and prune flannel
and kube-proxy leftovers.

sea1's CoreDNS ConfigMap is Argo-managed (explicit upstreams, internal and
reverse zones, `.consul`). The dry-run shows the stock Corefile replacing it,
but on Talos 1.14.6 the real run left the Argo-owned `data` untouched. Still
guard it: snapshot the live Corefile, re-patch it within a second of any
change while upgrade-k8s runs, and probe external, internal and `.consul`
names from a pod throughout.

Handle sea1 kubelets one host at a time after explicitly migrating its guests
off. Patch only `machine.kubelet.image` with `--mode=no-reboot`, verify the new
kubelet version and healthy workloads, then uncordon. VM continuity needs both
LAN and desktop service probes plus unchanged guest boot IDs/uptimes; desktop
Tailscale failover can fail private-address probes while LAN services stay up.

A Helm-hook Deployment can report no sync status while the Application is
Synced and ignore desired updates. Check `.status.resources[].hook` and live
annotations when a committed probe/config change does not land. Persistent
exporters should be ordinary resources: remove Helm hook metadata in Kustomize
and adopt the live object with the same committed metadata before verifying it.

Do not gate the next host solely on pod phase. Require full storage recovery,
VM services and router BGP peer states, prefix counts and session uptimes.
