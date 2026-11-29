# Talos config generation

Both clusters (Talos v1.14.6, Kubernetes v1.37.2, config contract v1.13) render
their machine configs with plain `talosctl` behind `infrastructure/talos/justfile`.
This records how the tree works, why it is plain talosctl, and what is still open.
Tags: **[P]** primary source, **[T]** tested here, **[S]** secondary or unverified.

## How the config is built

```text
infrastructure/talos/
  justfile, render.sh, check-ca.sh
  <cluster>/
    cluster.env                 # CLUSTER ENDPOINT CONTRACT TALOS K8S INSTALL_DISK
    nodes.tsv                   # host ip role schematic installer
    talsecret.sops.yaml         # talosctl secrets bundle, sops + Vault transit
    kubernetes-ca.crt           # what check-ca.sh holds the rendered CA to
    schematics/<name>.yaml|.id  # factory customization and its ID
    patches/{all,controlplane,worker}/NN-*.yaml
    patches/node/<host>/NN-*.yaml
    patches/staged/             # not rendered (fmt2: dual-stack)
    clusterconfig/              # rendered, gitignored, 0700
```

- `CONTRACT` (`--talos-version`) fixes the layout: v1.13 keeps the legacy
  v1alpha1 Kubernetes fields while the nodes run 1.14. `TALOS` is only the
  installer tag, `K8S` sets every Kubernetes image. Bump `TALOS`/`K8S`, never
  `CONTRACT` as a version bump.
- Each node gets the install-image patch, then `all/`, its role and
  `node/<host>/`, in filename order, through `talosctl machineconfig patch`.
  Not `gen config --config-patch`: that lands before role patches
  (`pkg/machinery/config/bundle/bundle.go`) [P].
- `talosctl validate --mode metal` runs on every output: `gen config` accepts
  legacy `.cluster.apiServer` patches under a v1.14 contract and only
  `validate` rejects them [T].
- Patches are YAML with comments; the rendered configs drop them. A patch may
  hold several documents (`04-vkube.yaml`).
- `just schematic <cluster> <name>` POSTs the YAML to factory.talos.dev and
  writes the ID; comments do not change it [T].
- sops dials Vault transit only through `infrastructure/vault/vault-connect-proxy.py`;
  `just gen` starts it and scopes `HTTPS_PROXY` to `render.sh`. The Talos
  client honours `HTTPS_PROXY` too (`x/net/http/httpproxy`), so a leftover one
  sends node connections to the CONNECT proxy and gets 403 (loopback relays excepted).
- sea1's live configs still have talhelper's document order: until the next
  apply, `just diff sea1 <node>` shows a pure reorder (59 lines, identical line
  multiset, no reboot). fmt2 diffs clean.
- `bin/vkube` reads the API endpoint from `cluster.env`.

Equivalence was proven on 2026-11-29 before switching: talhelper v3.1.17 and
render.sh output identical by kind/name on all 11 nodes, with a throwaway and
with the real bundle; `apply-config --dry-run` showed "No changes" on all 8
fmt2 nodes and the reorder above on the 3 sea1 nodes [T].

## Why not talhelper

`budimanjojo/talhelper` is archived; its last release, v3.1.17 (2026-08-26),
pins `talos/pkg/machinery v1.14.0-alpha.2` and recommends topf or talstomize [P].
Under a v1.14 contract that machinery names the secretbox key `key1`
(siderolabs/talos #13885, fixed in `570fe34f0` for v1.14.0 GA); live data is
under `key2`. Its "Kubernetes > 1.36 refused for contract v1.13" limit was its
own: `talosctl gen config --talos-version v1.13.0 --kubernetes-version 1.37.2`
renders what is live [T].

## Alternatives

| Option | Why not now | When it would win |
| --- | --- | --- |
| **topf** (postfinance, MIT, ~monthly) | The contract is the live node's version: only offline `render` honours `talosVersion`, and that also sets the installer tag [P] | If the wrapper grows into a tool: adopt it together with the multi-doc move |
| talstomize | 1 maintainer, no upgrades by design, POSTs schematics on every build [P] | — |
| talm (cozystack) | Rewrite as Helm-style charts; own age key, no sops/Vault [P] | — |
| Omni (SaaS or self-hosted) | Takes the PKI (no API caller can read `ClusterSecrets`), no release path off an unlocked cluster, import ends in both CA rotations; self-hosting sea1 needs a commercial licence [P] | Not for sea1 or fmt2; trial only on a throwaway cluster on SaaS Hobby |
| OpenTofu `siderolabs/talos` | Secrets land in state (R2, unencrypted here) unless ephemeral; plan shows a hash, not a config diff [P] | — |
| Pulumi, CABPT/CACPPT, talos-bootstrap | Stale or discontinued [P] | — |

topf traps, if adopted: a wrong `secretsPath` reads as a new cluster and offers
a fresh PKI (keep `check-ca.sh` in front, never `--confirm=false`); it re-renders
against the live node on every `apply`/`--dry-run`, so Vault and the proxy sit on
every diff and `NO_PROXY` must list the node subnets; it dials apid on :50000
itself with no `-e` relay [P].

An Omni hybrid (Omni sea1, talosctl fmt2) forks every Talos skill per cluster
and gives the cluster with public ingress, Ceph and KubeVirt a vendor-held PKI
and an outbound dependency, while its control-plane-only machine set cannot be
sequenced around guest migration and Ceph `noout`. If remote reachability is
the pain, give the desktop a tailnet route to apid first.

## Later: multi-doc layout

Bump `CONTRACT`, rewrite the `.cluster.*`, `.machine.kubelet`,
`nodeLabels`/`nodeAnnotations`, `features.kubePrism`, `sysctls`, `udev` and
`machine.files` patches into their documents (mapping in the 1.14 release notes
and docs.siderolabs.com `reference/configuration/document-map`), then prove it
as above on one node first. A v1.14 base render contains [T]:

- `FilesystemTrimConfig` (weekly trim). Delete it with `$patch: delete` on sea1:
  the SN200s are latched by large deallocates, and only the udev rule stands
  between them and a trim of the unencrypted `data` volume.
- `KubeFlannelCNIConfig`, `KubeProxyConfig` and `DiscoveryServiceConfig`
  defaults. Delete the flannel document and check how `KubeProxyConfig`
  expresses today's `proxy.disabled`, or both return under Cilium.
- `KubeEtcdEncryptionConfig` with `key2`, matching live data.

Talos 1.15 also moves etcd into `EtcdCAConfig` / `EtcdMemberConfig` for 1.15
contracts, mutually exclusive with `.cluster.etcd`, and `talosctl upgrade` then
detects each node's image itself [P, v1.15.0-beta.1 notes]. Doing the move once,
on contract v1.15, avoids two rewrites. Open: whether that rewrite needs reboots,
and whether Talos then passes `--authentication-config` itself.

## Not verified

- topf and talstomize against live nodes (read from source and docs only).
- Omni against sea1: Cilium device detection with a `siderolink` interface,
  vkube after the endpoint rewrite, putting an imported cluster under a
  template; whether SaaS Hobby counts as a free trial (30-day data deletion).
- OpenTofu's `openbao` key provider against Vault 2.0.1.
