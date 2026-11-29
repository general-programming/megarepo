# Talos config generator options

State as of 2026-11-29, for both clusters (Talos v1.14.6 nodes, Kubernetes v1.37.2,
config contract v1.13). Tags: **[P]** primary source (repo, release, source code,
official docs), **[T]** tested here, **[S]** secondary or unverified.

## talhelper status

- `budimanjojo/talhelper` is archived; last push and last release (v3.1.17) both
  2026-08-26 [P]. Release note: "This will be the last release of Talhelper ... I no
  longer have the time and motivation ... This repo will now be archived, and I suggest
  people who depend on this tool to migrate to ... topf and talstomize." Commit
  `113e7c757` ("last commit ever I promise") puts the same note in the README [P].
- v3.1.17 pins `talos/pkg/machinery v1.14.0-alpha.2` (published 2026-06-26) [P].
  Talos v1.14.0 GA shipped 2026-09-03, after the archive: no talhelper build has GA
  1.14 machinery.
- The secretbox `key1`/`key2` fix (siderolabs/talos `570fe34f0`, 2026-07-28,
  issue #13885) is 132 commits after alpha.2 and is in v1.14.0 GA [P]. talosctl 1.14.5
  with a v1.14 contract names the key `key2` [T].
- No successor fork: the one fork pushed since (adamgoodbar/talhelper) ends at upstream's
  last commit and has no releases; the repo has no GitHub Discussions [P].
- The prior conclusion holds. One correction: the "Kubernetes > 1.36 refused for
  contract v1.13" limit is talhelper's. `talosctl gen config --talos-version v1.13.0
  --kubernetes-version 1.37.2` renders configs identical to today's [T].

## What a replacement must cover

From `fmt2/talconfig.yaml` (432 lines), `sea1/talconfig.yaml` (1018 lines) and the justfile:

- fmt2: 8 VM nodes as two entries (3 CP, 5 workers; comma-separated IPs,
  `ignoreHostname`, DHCP), secure-boot installer, one schematic, 12 global + 4 CP +
  1 worker patches, a CA appended through `machineFiles` on both roles.
- sea1: 3 metal CP+worker nodes, each with bond0 (802.3ad) + br0, dual-stack static
  addresses, an MTU-capped default route, WWID install selector, a 6-extension schematic
  with console args, 2 labels, a Rook mon-ip annotation, a `data` UserVolume and 4 node
  patches; 13 global + 4 CP patches. Its `worker:` block is dead (no workers).
- No inline or extra manifests. Patches mix v1alpha1 strategic merges with documents
  (NetworkRuleConfig, EthernetConfig, StaticHostConfig, KubeAuthenticationConfig,
  ExtensionServiceConfig).
- Hard requirement: pin the legacy v1alpha1 Kubernetes layout (contract v1.13) while
  nodes run 1.14, with the installer tag independent of the contract.
- Workflow: render, `apply-config --dry-run` before every apply, one-node apply,
  `talosctl upgrade` / `upgrade-k8s` as in `.claude/skills/talos-rolling-upgrades`.

## Comparison

| Option | Health | Legacy contract on 1.14 nodes | Secrets (sops + Vault transit) | Diff before apply | Upgrades | Schematics | Migration | Lock-in |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| **talosctl + justfile** | Sidero upstream; v1.14.7 2026-11-24, 1.15 in beta [P] | Yes, `--talos-version` [T] | `--with-secrets <(sops -d …)`; sops 3.13.3 already uses the transit key | `apply-config --dry-run` [T] | `talosctl upgrade --image`, `upgrade-k8s` (what the skill already does) | wrapper builds the image from a recorded ID | ~1 day; prototype matches live on 11/11 [T] | none |
| **topf** (postfinance) | MIT, v0.6.2 2026-10-23, ~monthly; 2 main committers; machinery 1.14.7 on main [P] | **No**: contract = live node's version, then `talosVersion` (`Node.TalosVersion()`, v0.6.2 and main b77dc60). Only offline `render` honours `talosVersion`, which also sets the installer tag; no override for `apply`/`upgrade` [P] | shells out to `sops` for every file, then `vals`; reads `talsecret.sops.yaml` as-is via `secretsPath` [P] | `apply --dry-run` (exit 2 on change), redacted [P] | `topf upgrade` with drain/staging; k8s via talosctl [P] | `@schematic.yaml`, local ID, per node [P] | forces the multi-doc move at adoption | low (patch dirs) |
| talstomize | 1 maintainer (plus a bot), created 2026-08-06, v1.0.5 2026-11-28 [P] | Yes, with an explicit `machine.install.image` patch: `talosVersion: v1.13.0` is then contract only. `diff` compares the running version to that patch's tag and skips its extension and kernel-arg checks [P] | `sops --decrypt` for the bundle only; patches get `${VAR}` substitution over the whole file, comments included [P] | `diff` vs live config, version, extensions [P] | none by design [P] | POSTs schematic each build; secure-boot not documented [P] | medium; an unconditional static hostname patch from the node name runs first (fmt2 uses `auto: stable`) [P] | low; bus factor 1 |
| talm (cozystack) | Apache-2.0, v0.36.0 2026-10-20, monthly minors [P] | Yes, `templateOptions.talosVersion` [P] | own age key (`talm.key`), no sops/Vault [P] | drift preview on apply [P] | wraps `upgrade`; no `upgrade-k8s` [P] | chart values | high: rewrite as Helm-style charts + node files | medium (vendored charts) |
| Omni SaaS / self-hosted | BSL-1.1 (MPL-2.0 on 2030-11-20), v1.14.1 2026-11-27 [P] | Yes: base config is generated against the cluster's initial Talos version for life (`client/pkg/machineconfig`) [P] | Omni generates and keeps the PKI; no API caller, Admin included, can read it [P]; no sops | `omnictl cluster template diff` (resources), UI config history [P] | Omni-orchestrated; control planes roll one at a time and cannot be locked [P] | `ExtensionsConfigurations` + `KernelArgs` [P] | in-place `omnictl cluster import`, then CA rotation [P] | high: no release path, PKI not exportable [P] |
| OpenTofu `siderolabs/talos` | MPL, v0.12.0 2026-09-21, v0.13 alphas [P] | Yes, `talos_version` [P] | secrets land in state unless ephemeral + write-only (OpenTofu ≥ 1.11) [P] | the config is a Sensitive attribute: plan shows a hash, not a config diff [P] | `talos_machine` image upgrade + drain, `talos_cluster` upgrade-k8s [P] | `talos_image_factory_schematic` [P] | adopt 11 machines into state; `talos_machine` import is v0.13-alpha [P] | medium |
| Pulumi `pulumiverse/talos` | v0.8.1 2026-07-29, bridges TF provider v0.11.0 + machinery v1.13.0 [P] | — | as TF | — | — | — | `pulumi/` is an empty skeleton | drop |
| CABPT / CACPPT / Sidero Metal | READMEs: "no longer actively developing", use Omni [P] | | | | | | | drop |
| talos-bootstrap | last release 2025-04-29 [P] | | | | | | | drop |

Templating front-ends (minijinja, CUE, KCL, Jsonnet, Helm) only produce patch files for
the talosctl route; onedr0p/home-ops renders minijinja and pipes it into
`talosctl machineconfig patch` [P]. These configs are static enough not to need one.

Terraform state here lives in an R2 bucket with no state encryption configured
(`terraform/justfile`, `terraform/auth/main.tf`). OpenTofu's `openbao` key provider is
documented as compatible with Vault 1.14 only, not later BUSL Vault such as this 2.0.1
server [P].

## Secrets in topf and talstomize

Neither embeds sops: both run the `sops` binary, so anything sops decrypts works,
`hc_vault_transit` included, and neither needs sops glue of its own [P].

| | topf v0.6.2 / main | talstomize v1.0.5 |
| --- | --- | --- |
| Where the bundle lives | `secretsPath` (default `secrets.yaml` beside `topf.yaml`), or a `secretsProvider` binary run as `<bin> secrets get\|put <cluster>` (stdout/stdin YAML) | `secrets:` path |
| Decryption | every non-template file (bundle, `topf.yaml`, patches, schematics): `sops filestatus`, then `sops decrypt`, then `vals eval` if a value starts `ref+<scheme>://` (`internal/secrets/resolver.go`) | bundle only, when it has a top-level `sops:` key (`internal/sops/sops.go`); no vals |
| Generation | a missing bundle is generated (prompt unless `--confirm=false`) and written via `sops encrypt --filename-override`. v0.6.2 writes plaintext if that call fails for any reason; main (4726397, unreleased) aborts unless sops is absent or no creation rule matches | never |
| Output | bundle keys, sops- and vals-resolved values and the live node's secrets are masked (`--redact`, default on) | not masked |

- A wrong `secretsPath` reads as a new cluster and topf offers a fresh PKI. Keep
  `check-ca.sh` in front of every apply and never pass `--confirm=false`.
- sops honours `HTTPS_PROXY`, so `vault-connect-proxy.py` works unchanged. The Talos
  client honours it too (`pkg/machinery/client/dialer/proxy.go`, `x/net/http/httpproxy`),
  as does the talosctl talstomize runs: with only `NO_PROXY=factory.talos.dev`, every
  node connection goes to the CONNECT proxy and gets 403. Add the node subnets to
  `NO_PROXY` (CIDRs work), or put a `sops` wrapper that sets the proxy first on `PATH`.
- topf re-renders against the live node on every `apply`, `apply --dry-run` and
  `upgrade`, so Vault and the proxy sit on every diff. The talosctl wrapper needs them
  only for `gen`.
- topf dials each node's apid on :50000 itself, with an os:admin cert minted from the
  bundle (`internal/topf/client.go`). It has no `-e` relay, so the port-forward path
  in talos-rolling-upgrades does not apply.

topf, concretely: `<cluster>/topf.yaml` (clusterName, clusterEndpoint,
kubernetesVersion, talosVersion, `schematicId: "@schematics/<name>.yaml"`,
`secretsPath: talsecret.sops.yaml`, nodes with host/ip/role) beside the same
`all/`, `control-plane/`, `worker/`, `node/<host>/` patch files, and recipes such as

```bash
HTTPS_PROXY=http://127.0.0.1:15079 NO_PROXY=factory.talos.dev,<node subnets> \
  topf --topfconfig sea1/topf.yaml --nodes-filter '^sea1-k8s-2$' apply --dry-run
```

That replaces `render.sh`, `cluster.env` and `nodes.tsv`: about the same amount of
glue, plus a binary in `devenv.nix`. talstomize needs `secrets: talsecret.sops.yaml`,
every patch listed by path per role or node, a per-node install-image patch, and the
same `NO_PROXY` (it shells out to talosctl and POSTs schematics on every build).

## Omni for sea1

### Licence and price [P]

- SaaS Hobby: free, "up to 10 nodes · 2 users", "solo and small setups", clusters on
  Talos community edition; announced at TalosCon (Sidero blog, 2026-10-23). The pricing
  page states no use restriction, support level or SLA; a third-party issue reports
  community support only [S]. Three nodes fit.
- SaaS Startup: $25/node/month, up to 50 nodes: $75/month for sea1.
- SaaS terms (siderolabs.com/omni-msa, EULA effective March 2026): use "solely for
  Customer's internal business operations"; free-of-charge services are "AS IS", can be
  terminated at Sidero's discretion, and their "Customer Data may be deleted after
  thirty (30) days". Whether Hobby counts as that free trial is not stated. The 99%
  monthly SLA credits 2% of fees, so nothing on Hobby, and excludes self-hosted.
- Self-hosted: the BSL grant covers only evaluation and "personal use in a home lab";
  "any environment on which Customer's own development, operations, or business
  depends ... requires a commercial license, regardless of how that environment is
  designated". Sidero's guidance adds "there is no free production tier regardless of
  size". sea1 carries the public ingress, databases and Ceph, so self-hosting it needs
  a licence. No self-hosted list price; Enterprise Linux ($25/core/year, unstated
  minimums) and the Director plans include Omni Enterprise; Director Plus on-prem starts
  at 100 cores. The BSL does not govern SaaS use.

### What Omni takes over

- **PKI.** Import reads the cluster secrets into Omni's state (SaaS: AES-256 at rest,
  master key in Sidero's Vault). No API caller, Admin included, can read
  `ClusterSecrets` (`internal/pkg/authz/decide_test.go`), so `talsecret.sops.yaml` stops
  being authoritative and cannot be refreshed. With etcd backups enabled the vendor
  holds both the snapshots and the secretbox key [inference].
- **Import.** `omnictl cluster import --nodes … --initial-talos-version …
  --initial-kubernetes-version … --dry-run`, then without `--dry-run`: no reinstall,
  no Omni image. It saves a zip of the live configs, adds `SideroLinkConfig`,
  `EventSinkConfig` and `KmsgLogConfig` documents, keeps factory schematics, turns
  each node's difference from a generated default into a patch and locks the cluster.
  `omnictl cluster unlock` hands over. The cluster stays `tainted-by-importing` until
  `secret rotate talos-ca` and `secret rotate kubernetes-ca`, which repeats the
  k8s-ca-rotation work (Vault kubernetes auth CA, `kubernetes-ca.crt`, pod restarts).
- **Endpoint.** `cluster.controlPlane.endpoint` is forbidden; Omni sets it to its own
  per-cluster load balancer on the SideroLink address (`cluster_loadbalancer.go`) and
  rewrites the control-plane static pods at unlock. Workloads keep running while Omni is
  unreachable (KubePrism, discovery). vkube's direct path to :6443 is untouched [S].
- **Config.** Patches at cluster, machine-set or machine scope. sea1's
  `.cluster.apiServer.extraArgs`, `auditPolicy`, `KubeAuthenticationConfig`,
  `StaticHostConfig`, `NetworkRuleConfig`, `ExtensionServiceConfig`, sysctls, udev,
  bond/bridge/addresses and `UserVolumeConfig` are all outside the forbidden list
  (`client/pkg/omni/resources/omni/config_patch.go`); only `audit-log-*` extraArgs are
  silently dropped. Forbidden: CAs, tokens, `KubeEtcdEncryptionConfig`,
  `machine.install.disk`/`image`/`extensions`, `UnattendedInstallConfig` (install disk
  is `MachineInstallDiskConfig`; static IPs for a fresh install go in `KernelArgs`).
  Extensions (kata included) and console args move to `ExtensionsConfigurations` and
  `KernelArgs`; changing either re-images the node. The installer tag follows the
  cluster's Talos version while the contract stays the initial one, which meets the
  legacy-layout requirement. `talosctl apply-config` is blocked.
- **Network.** Each node dials the Omni endpoint on 443/tcp and 51820/udp, or carries
  WireGuard in gRPC over 443 through a CONNECT proxy. This is host traffic on a separate
  `siderolink` interface, which Talos's ingress firewall already accepts; br0 and pod
  egress are not in its path. Check Cilium's device auto-detection does not adopt
  `siderolink` before importing [S]. Losing that egress, which sea1 has had trouble with,
  loses management, not workloads.
- **Access and break glass.** talosctl and kubectl go through Omni's proxy with Omni
  login. Break glass on SaaS is enabled by Sidero support, and yields `os:operator`,
  which "does not permit `ApplyConfiguration`"; the os:admin talosconfig exists only in
  debug builds (`management.go` `getRaw`). Until talos-ca is rotated the existing
  os:admin talosconfig still works: keeping it means living with the taint.
- **Upgrades.** Omni drains, upgrades and uncordons, control planes first with etcd
  checks, and runs `upgrade-k8s`-like steps. Control-plane machine sets roll one machine
  at a time and cannot be locked; every sea1 node is a control plane, so the per-node
  steps in talos-rolling-upgrades (cordon-ahead guest migration, CNPG promote, Ceph
  `noout`, sentinel failover) can only be sequenced with healthcheck Jobs, which gate
  Talos upgrades only, not config changes or Kubernetes upgrades. A cluster patch rolls
  to all three nodes; one-node trials need machine-scoped patches.
- **GitOps.** Cluster templates in git (`omnictl cluster template validate`, `diff`,
  `sync`) with a service-account token; machines are named by UUID. Whether an imported
  cluster can be put under a template is not documented.
- **Identity.** SaaS logs in through Auth0 (GitHub and others), SAML by support ticket;
  self-hosted needs Auth0, OIDC or SAML. authentik runs on sea1, so as Omni's IdP it
  would make sea1's recovery depend on sea1; SaaS's own login avoids that. Audit log for
  Auditor and Admin roles, exportable.
- **Leaving.** No release path for an unlocked cluster: `import abort` works only while
  locked, `cluster delete` tears machines down. After CA rotation no os:admin credential
  exists outside Omni, so the exit is a node-by-node reinstall into a new cluster, with
  Ceph and KubeVirt moved each time.

### Hybrid against one toolchain

What sea1 would gain: a management path that does not need apid reachable from the
desktop (nodes dial out, replacing the port-forward and socat relays), streamed machine
logs, config history, an audit log, one-command CA rotation and S3 etcd backups.

What it costs:

- **Hybrid (Omni sea1, talosctl fmt2).** Two toolchains, accounts and mental models;
  talos-rolling-upgrades, k8s-ca-rotation, vkube and talos-ingress-firewall fork per
  cluster. The cluster with public ingress, Ceph and KubeVirt is the one that gains an
  outbound dependency and a vendor-held PKI, and its upgrade constraints are the ones
  Omni's automation cannot sequence. An Omni outage stops sea1 management; losing the
  account loses sea1's PKI.
- **talosctl for both.** One procedure set, PKI in git under sops, no outbound
  dependency. The blast radius is an operator mistake, bounded by `apply-config --dry-run`
  and one-node applies.
- **topf for both.** One toolchain with redacted diffs and drain-aware upgrades, at the
  price of the multi-doc move at adoption and Vault on every diff.

The hybrid is not worth it. If remote reachability is the pain, give the desktop a
tailnet route to apid first.

## Recommendation

1. **Plain `talosctl gen config` + `talosctl machineconfig patch` behind the justfile,
   for both clusters.** It is Sidero's documented "Reproducible Machine Configuration"
   workflow (pinned `--talos-version`, `--with-secrets`, patch files) [P], keeps contract
   v1.13 as long as needed, uses the same binary for the later multi-doc move, keeps
   sops + Vault transit unchanged with the proxy needed only at render, and adds no
   dependency. Proven equal to live on all 11 nodes [T].
2. **topf**, if the wrapper grows into a tool. Best-maintained dedicated generator, same
   patch-directory model, sops and vals through the binaries, redacted diffs. Adopt it
   together with the contract bump, since it cannot keep v1.13 on nodes running 1.14.

Not Omni, for sea1 alone or both: see [Hybrid against one toolchain](#hybrid-against-one-toolchain).

## Migration sketch (talosctl + justfile)

### Layout

```text
infrastructure/talos/
  justfile                      # gen / diff / apply / upgrade / upgrade-k8s
  render.sh                     # called by just gen
  <cluster>/
    cluster.env                 # CLUSTER ENDPOINT CONTRACT TALOS K8S INSTALL_DISK
    nodes.tsv                   # host ip role schematic installer
    talsecret.sops.yaml         # unchanged; already the talosctl secrets-bundle format
    schematics/<name>.yaml      # factory customization
    schematics/<name>.id        # its ID, written by just schematic
    patches/all/NN-*.yaml
    patches/controlplane/NN-*.yaml
    patches/worker/NN-*.yaml
    patches/node/<host>/NN-*.yaml
    clusterconfig/              # rendered, gitignored, 0700 (as today)
```

### Mapping

| talconfig.yaml | New home |
| --- | --- |
| `clusterName`, `endpoint` | `cluster.env` |
| `talosVersion: v1.13.0` | `CONTRACT=v1.13.0` |
| `kubernetesVersion: v1.36.0` + the five-image patches | `K8S=1.37.2`; delete the image patches (output identical [T]) |
| `installerURLTmpl` tag | `TALOS=v1.14.6` |
| `schematic`, `machineSpec.secureboot` | `schematics/`; `installer` column (`metal-installer` / `metal-installer-secureboot`) |
| `installDisk` / `installDiskSelector` | `INSTALL_DISK` / node patch `machine.install.diskSelector` with `INSTALL_DISK=` |
| `additionalMachineCertSans` | `all/` patch `machine.certSANs` |
| `additionalApiServerCertSans` | `controlplane/` patch `cluster.apiServer.certSANs` |
| `allowSchedulingOnControlPlanes` | `controlplane/` patch: `cluster.allowSchedulingOnControlPlanes: true` and `$patch: delete` on the `node.kubernetes.io/exclude-from-external-load-balancers` label |
| `machineFiles` | role patch `machine.files` |
| `patches`, `controlPlane.patches`, `worker.patches`, `nodes[].patches` | one file each under `all/`, `controlplane/`, `worker/`, `node/<host>/`, verbatim with their comments |
| `hostname` | node patch `HostnameConfig` (`auto: off`); fmt2 keeps the generated `auto: stable` |
| `nameservers` | `ResolverConfig` (`searchDomains.disableDefault: false` to match byte-for-byte) |
| `networkInterfaces` bond / bridge | `BondConfig` + `BridgeConfig`; a default route has no `destination` |
| `nodeLabels`, `nodeAnnotations` | node patch `machine.nodeLabels` / `machine.nodeAnnotations` |
| `userVolumes` | `UserVolumeConfig` |
| comma-separated `ipAddress` | one `nodes.tsv` row per IP |

Roughly 46 inline patches move verbatim plus ~10 written files. talhelper already emits
network, hostname, resolver and volumes as documents, so nothing is converted between
layouts.

### Render

Tested on both clusters [T]:

```bash
#!/usr/bin/env bash
set -euo pipefail
cd "$1"; source cluster.env; umask 077; mkdir -p clusterconfig
base=$(mktemp -d); trap 'rm -rf "$base"' EXIT
talosctl gen config "$CLUSTER" "$ENDPOINT" --with-secrets <(sops -d talsecret.sops.yaml) \
  --talos-version "$CONTRACT" --kubernetes-version "$K8S" --install-disk "$INSTALL_DISK" \
  --with-docs=false --with-examples=false --output-types controlplane,worker -o "$base"
while read -r host ip role schematic installer; do
  [[ -z $host || $host == \#* ]] && continue
  printf 'machine:\n  install:\n    image: factory.talos.dev/%s/%s:%s\n' \
    "$installer" "$(<"schematics/$schematic.id")" "$TALOS" > "$base/image.yaml"
  args=(-p "@$base/image.yaml")
  for f in patches/all/*.yaml "patches/$role"/*.yaml "patches/node/$host"/*.yaml; do
    [[ -e $f ]] && args+=(-p "@$f")
  done
  talosctl machineconfig patch "$base/$role.yaml" "${args[@]}" -o "clusterconfig/$host.yaml"
  talosctl validate --mode metal -c "clusterconfig/$host.yaml" >/dev/null
done < nodes.tsv
```

Recipes: `diff` = `talosctl --talosconfig clusterconfig/talosconfig -n <ip> apply-config
--dry-run -f clusterconfig/<host>.yaml`; `apply` drops `--dry-run`; `upgrade` =
`talosctl upgrade -n <ip> --image factory.talos.dev/<installer>/<id>:$TALOS`;
`schematic` = POST `schematics/<name>.yaml` to `https://factory.talos.dev/schematics`
and write the returned ID. Keep the existing `clusterconfig/talosconfig`.

- Node patches must be passed to `machineconfig patch`: `gen config` applies
  `--config-patch` before role patches (`pkg/machinery/config/bundle/bundle.go`) [P].
- Keep the `validate` step: `gen config` accepts legacy `.cluster.apiServer` patches
  under a v1.14 contract and only `validate` rejects them ("kube-apiserver config is
  already set in v1alpha1 config") [T].
- Pin talosctl to the node version (devenv ships 1.14.5; nodes run 1.14.6).

### Proof before switching

Run on 2026-11-29 against a prototype of this layout [T]:

1. Offline: render talhelper and the new tree with one throwaway bundle
   (`talhelper gensecret`), compare documents keyed by kind/name, e.g.
   `diff <(yq -s -S 'sort_by(.kind // "", .name // "")' a.yaml) <(… b.yaml)` (the
   installed `yq` is the jq-syntax Python one). Result: 11/11 identical.
2. Live, the skill's method: fetch each node's `machineconfig v1alpha1` into a 0600
   file, copy its secret fields into the rendered config, `apply-config --dry-run`.
   Result: all 8 fmt2 nodes "No changes."; all 3 sea1 nodes a pure document reorder
   (59 lines moved, identical line multiset, no reboot). Non-secret fields matched
   live on all 11 nodes.

Repeat both on the committed tree (comments moved, real `talsecret.sops.yaml`), then
remove talhelper from `devenv.nix` and the talhelper text from the justfile and the
talos-rolling-upgrades skill. Applying is optional: a no-op on fmt2, a reorder on sea1.

### Effort

About one focused day: half a day moving patches with comments, two hours on the
justfile, one to two hours on the proof, an hour on skill and devenv updates. topf would
be two to three days because the multi-doc move comes with it. Omni for sea1 is two to
four days (import, both CA rotations with the Vault and vkube follow-up, patch cleanup,
forked skills) before any licensing question.

## Later: multi-doc layout

Same tool: bump `CONTRACT`, rewrite `.cluster.*`, `.machine.kubelet`,
`nodeLabels`/`nodeAnnotations`, `features.kubePrism`, `sysctls`, `udev` and
`machine.files` patches into their documents (mapping in the 1.14 release notes and
docs.siderolabs.com `reference/configuration/document-map`), then prove it as above on one
node first. A v1.14 base render contains [T]:

- `FilesystemTrimConfig` (weekly trim). Delete it with `$patch: delete` on sea1: the
  SN200s are latched by large deallocates, and only the udev rule stands between them
  and a trim of the unencrypted `data` volume.
- `KubeFlannelCNIConfig`, `KubeProxyConfig` and `DiscoveryServiceConfig` defaults.
  Delete the flannel document (topf's migration skill [S]) and check how
  `KubeProxyConfig` expresses today's `proxy.disabled`, or both return under Cilium.
- `KubeEtcdEncryptionConfig` with `key2`, matching live data.

Talos 1.15 also moves etcd into `EtcdCAConfig` / `EtcdMemberConfig` for 1.15
contracts, mutually exclusive with `.cluster.etcd`, and `talosctl upgrade` then detects
each node's image itself [P, v1.15.0-beta.1 notes]. Doing the move once, on contract
v1.15, avoids two rewrites.

## Not verified

- Omni against sea1: Cilium device detection with a `siderolink` interface, vkube after
  the endpoint rewrite, whether multi-document patches work as `file:` template patches,
  putting an imported cluster under a template, and the SideroLink endpoint's address
  families.
- Whether Hobby is a "trial" under the Omni terms' free-of-charge clause (30-day data
  deletion), and its support level beyond third-party reports.
- topf and talstomize against live nodes (read from source and docs only).
- Whether the multi-doc rewrite needs reboots, and whether Talos then passes
  `--authentication-config` itself (the patch comments say the legacy path does not).
- OpenTofu's `openbao` key provider against Vault 2.0.1.
- That pulumi-talos rejects 1.14 documents (inferred from its machinery version).
- Self-hosted Omni production pricing (sales-only).

## Decisions for the owner

1. Adopt the talosctl wrapper now, or topf together with the multi-doc move.
2. When to leave contract v1.13: with Talos 1.15 (one rewrite) or on 1.14 now.
3. Drop the 1.36 anchor and the five image patches for a single `K8S` value.
4. Keep rendered configs in `clusterconfig/` or render to tmpfs and pipe to `apply-config`.
5. Omni: not recommended. If trialled, use SaaS Hobby on a throwaway cluster (free and
   licence-clean as evaluation), not an import of sea1.
6. Unrelated, found while diffing: sea1's IPv6 Service CIDR is `d40:10:96::/108` (live,
   six Services use it), outside `fd00::/8` while pods use `fd40:10:244::/56`. It looks
   like a dropped `f`.
