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
| **topf** (postfinance) | MIT, v0.6.2 2026-10-23, ~monthly; 2 main committers; machinery 1.14.7 [P] | **No**: contract = node's running version first (`internal/topf/node.go`, v0.6.2 and main) [P] | sops auto-decrypt, vals `ref+vault://`; reads talsecret as-is [P] | `apply --dry-run` (exit 2 on change), redacted [P] | `topf upgrade` with drain/staging; k8s via talosctl [P] | `@schematic.yaml`, local ID, per node [P] | forces the multi-doc move at adoption | low (patch dirs) |
| talstomize | 1 maintainer, created 2026-08-06, v1.0.5 2026-11-28 [P] | Partly: one `talosVersion` is contract and tag; an explicit install-image patch wins, then `diff` reports a version mismatch [P] | sops for the bundle; `${VAR}` substitution over whole files, comments included [P] | `diff` vs live config, version, extensions [P] | none by design [P] | POSTs schematic each build; secure-boot not documented [P] | medium; adds an implicit hostname patch (fmt2 uses `auto: stable`) [S] | low; bus factor 1 |
| talm (cozystack) | Apache-2.0, v0.36.0 2026-10-20, monthly minors [P] | Yes, `templateOptions.talosVersion` [P] | own age key (`talm.key`), no sops/Vault [P] | drift preview on apply [P] | wraps `upgrade`; no `upgrade-k8s` [P] | chart values | high: rewrite as Helm-style charts + node files | medium (vendored charts) |
| Omni SaaS / self-hosted | BSL-1.1 (MPL-2.0 on 2030-11-20), v1.14.1 2026-11-27 [P] | import keeps the initial contract [P] | Omni holds the PKI in its etcd; self-hosted storage key can sit in Vault [P]; no sops | UI/omnictl [S] | Omni-orchestrated | native | `omnictl cluster import`; cluster locked, SideroLink docs added, CA rotation to clear `tainted-by-importing` [P] | high |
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

Omni pricing [P, siderolabs.com/pricing]: Hobby free up to 10 nodes and 2 users (this
estate has 11 nodes); Startup $25/node/month. The BSL grant allows "personal use in a
home lab", but not use for "any environment on which Customer's own development,
operations, or business depends".

## Recommendation

1. **Plain `talosctl gen config` + `talosctl machineconfig patch` behind the justfile.**
   It is Sidero's documented "Reproducible Machine Configuration" workflow (pinned
   `--talos-version`, `--with-secrets`, patch files) [P], keeps contract v1.13 as long
   as needed, uses the same binary for the later multi-doc move, keeps sops + Vault
   transit unchanged, and adds no dependency. Proven equal to live on all 11 nodes [T].
2. **topf**, if the wrapper grows into a tool. Best-maintained dedicated generator, same
   patch-directory model, sops and vals built in. Adopt it together with the contract
   bump, since it cannot keep v1.13 on nodes running 1.14.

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
be two to three days because the multi-doc move comes with it; Omni is several days plus
licensing and a CA rotation.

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

- Omni beyond its docs: interaction with vkube's `KubeAuthenticationConfig`, diff UX,
  air-gapped operation with Vault.
- topf and talstomize against live nodes (read from source and docs only);
  talstomize's hostname patch on fmt2.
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
5. Omni only if paying (11 nodes is past Hobby) or if the BSL home-lab grant covers
   this use.
6. Unrelated, found while diffing: sea1's IPv6 Service CIDR is `d40:10:96::/108` (live,
   six Services use it), outside `fd00::/8` while pods use `fd40:10:244::/56`. It looks
   like a dropped `f`.
