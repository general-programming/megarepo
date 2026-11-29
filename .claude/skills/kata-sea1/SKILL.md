---
name: kata-sea1
description: Run pods in Kata Containers microVMs on sea1 — roll the runtime onto a Talos node, the Cilium prerequisite, how the VM is sized, and what a sandboxed pod costs. Use when opting a workload into runtimeClassName kata, adding the extension to a node, or debugging a kata pod that will not start or cannot reach Services.
---

# Kata Containers on sea1

`siderolabs/kata-containers` registers containerd handlers `kata` (Cloud
Hypervisor) and `kata-qemu`. RuntimeClass `kata` lives in
`argocd/apps/infra/kata` and schedules only onto nodes labelled
`generalprogramming.org/kata=true`.

## Adding a node

Follow `../talos-rolling-upgrades/SKILL.md` with the kata schematic
(`infrastructure/talos/sea1/schematics/metal.yaml`). The Talos version does not change, so verify with:

```sh
talosctl -n <ip> get extensions          # kata-containers + the new schematic ID
talosctl -n <ip> ls /etc/cri/conf.d      # 10-kata-containers.part
```

Label the node only after that, as a `machine.nodeLabels` patch with
`--mode=no-reboot`, then record it in the node's `patches/node/<host>/02-node-metadata.yaml`. A label on a node
without the runtime leaves kata pods in ContainerCreating; they never fall
back to runc. Do not select on Talos's own `extensions.talos.dev/kata-containers`
label: its value is the Kata version and changes on upgrade.

## Cilium

Kata pods reach ClusterIPs only with `socketLB.hostNamespaceOnly: true`
(set in `argocd/apps/infra/cilium/sea1/application.yaml`): the guest's
`connect()` never reaches the host socket-LB hook. Confirm per agent with
`cilium-dbg status --verbose` showing `Socket LB Coverage: Hostns-only`.
Restarting an agent costs pods on that node a few seconds of DNS timeouts.

## Sizing and cost

- The VM gets 1 vCPU plus the pod's CPU limits and 2048 MiB plus its memory
  limits. A pod with no limits is a 1 vCPU guest: set limits.
- An idle sandbox costs about 270 MB of host RSS (cloud-hypervisor, the shim,
  virtiofsd). None of it is charged to the pod cgroup, so `kubectl top pod`
  shows only a few MiB and pod memory limits do not bound the VMM.
- The rootfs and filesystem volumes are virtiofs.

## Smoke test

A pod with `runtimeClassName: kata` must land on a labelled node and report a
guest kernel that differs from the node's (`uname -r` vs
`kubectl get node -o wide`). Then check cluster DNS, a ClusterIP over TCP and
v4/v6 egress from inside it.
