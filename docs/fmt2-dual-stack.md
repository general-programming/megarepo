# fmt2 dual-stack (blocked)

fmt2 runs IPv4 only: `10.244.0.0/16` pods, `10.96.0.0/12` Services, and Cilium
with `ipv6.enabled: false` (`argocd/apps/infra/cilium/fmt2/application.yaml`).

**Blocked on node addressing.** Each node's `ens18` carries its
`10.65.67.x/24` and a link-local `fe80::/64` only. Something on the LAN sends
RAs (there is a v6 default route via a link-local gateway), but no global or
ULA prefix is taken, so the kubelet has no v6 InternalIP and pods would get v6
addresses with no path off-node.

## Remaining

1. Give the fmt2 LAN a v6 prefix: static per node, as sea1 does in
   `infrastructure/talos/sea1/patches/node/<host>/05-network.yaml`, or
   SLAAC/DHCPv6 if the fabric hands one out.
2. Move `infrastructure/talos/fmt2/patches/staged/dual-stack.yaml` into
   `patches/all/`. It appends `fd00:cafe:cafe:1::/56` (pods) and
   `fd00:cafe:cafe:2::/108` (Services) after the v4 ranges. Keep v4 first:
   reordering flips the primary family and re-IPs every Service, while
   appending leaves existing Services SingleStack on their current IPs.
3. Apply it to one control plane and watch its apiserver come back before the
   other two, then the workers. `cluster.network` applies without a reboot.
4. In the same change, set Cilium `ipv6.enabled: true` and
   `ipv6NativeRoutingCIDR: fd00:cafe:cafe:1::/56` (native routing, no tunnel).
5. Verify: every node has a v6 `podCIDR`, kube-controller-manager shows both
   ranges, a `PreferDualStack` test Service gets two ClusterIPs, and existing
   Services are unchanged.
