# Kubernetes CA rotation (fmt2, sea1)

Rotates the Kubernetes API CA (`cluster.ca`) on a Talos cluster so every client
certificate it ever issued stops working. Run fmt2 first, then sea1, never both
at once. Prepared 2026-11-29 against Talos v1.14.6, Kubernetes v1.37.2, Cilium
1.20.5, Vault 2.0.1 (kubernetes auth plugin v0.24.1).

## What `talosctl rotate-ca --kubernetes` does (v1.14.6 source)

- One command, no pause, no resume. It generates the new CA **in the client**
  and prints the current issuing CA **and** the new CA, each as base64
  `crt:`/`key:` lines, to stdout. That output is the only copy of the new key
  outside the machine configs: send it to a private file, never a terminal.
  The dry-run prints both keys too.
- Phases, each applied node by node (control planes in flag order, then
  workers) with `ApplyConfiguration --mode=no-reboot`; before each node it
  requires a healthy kubelet, then waits for the kubelet to stop and come back:
  1. append the new CA to `cluster.acceptedCAs`;
  2. `cluster.ca` = new (workers: cert only), `acceptedCAs` = [old]. The
     apiserver serving cert, kcm/scheduler kubeconfigs and the kcm signing CA
     switch to the new CA. It then waits until every control plane's kcm
     client cert is new-CA and kube-apiserver/kcm/scheduler are Ready on the
     new secrets;
  3. drop the old CA from `acceptedCAs`, wait again for the static pods.
- Kubelets restart three times per node. On the third restart Talos finds the
  kubelet client cert no longer verifies, deletes `/var/lib/kubelet/pki` and the
  kubeconfig, and the kubelet re-bootstraps with the bootstrap token (CSR
  auto-approved, signed by kcm with the new CA). Serving certs are self-signed
  here and regenerated on every restart.
- Untouched: Talos API CA (with `--talos=false`), aggregator/front-proxy CA,
  service-account signing key, etcd CA, bootstrap token, secretbox key. With
  `--talos=false` it writes nothing locally (`-o talosconfig` is for the Talos CA).
- `kube-root-ca.crt` carries only the issuing CA (kcm `root-ca-file`), so it flips
  old → new in phase 2, when the apiservers start serving new-CA certs.
  In-cluster clients on client-go ≥ v0.36 re-read the projected `ca.crt` every
  5 min (`ClientsAllowCARotation`, beta and on since 1.36); older or custom
  clients keep the old CA until restarted.
- **Use talosctl v1.14.6.** v1.14.5 (the devenv's) lacks ba1ae32da "wait for
  control plane static pods during Kubernetes CA rotation" and can drop the old
  CA while kcm still holds an old-CA cert, leaving kubelets unable to get new
  client certs. A sha256-verified release binary is in the private dir.
- apid is not restarted, so the relay anchor can be any control plane.

## Decisions before running

1. **Threat model.** If the old certificates were minted from a leaked secrets
   bundle (talsecret or a machine config), this rotation is not enough: the
   same bundle holds the Talos CA (an os:admin talosconfig reads the *new* CA
   key back out of the machine config), the service-account key (forge SA
   tokens), the aggregator CA (forge a `front-proxy-client` cert and impersonate
   anyone, `system:masters` included), the etcd CA and the bootstrap token (join
   as a node, get a new-CA node cert). Decide whether to rotate those too. If
   only certificate files leaked, this is sufficient.
2. **Where rotate-ca runs.** From this desktop every path (relay, kubectl,
   Vault) rides the in-cluster Tailscale connectors ts-connector-fmt2
   (10.65.67.0/24) and ts-connector-sea1 (10.3.2.0/23). The rotation restarts no
   pods, but if the connection drops mid-run rotate-ca stops half way. Running
   it in tmux on a LAN host removes that dependency at the cost of copying the
   admin talosconfig there.
3. **Ceph `noout` on sea1** (cheap insurance if a node stays NotReady).

## Setup (both clusters)

Run everything in bash: the snippets rely on word splitting (`$KB`, `$WFLAG`, `$NODES`).

```sh
cd ~/src/megarepo
export VAULT_ADDR=http://10.65.67.27:8201 BAO_ADDR=http://10.65.67.27:8201
P=~/tmp/k8s-ca-rotation-2026-11-29; umask 077     # chmod 700; all secrets live here
TC=$P/bin/talosctl-linux-amd64; $TC version --client --short   # must say v1.14.6
OPENSSL=$(nix build --no-link --print-out-paths nixpkgs#openssl.bin)/bin/openssl
fp() { $OPENSSL x509 -in "$1" -noout -fingerprint -sha256 | cut -d= -f2; }
vssh localadmin@10.65.67.100 -o BatchMode=yes true
socat TCP-LISTEN:15071,bind=127.0.0.1,fork,reuseaddr EXEC:"vssh localadmin@10.65.67.100 -o BatchMode=yes nc 10.65.67.45 50000" &
socat TCP-LISTEN:15072,bind=127.0.0.1,fork,reuseaddr EXEC:"vssh localadmin@10.65.67.100 -o BatchMode=yes nc 10.3.2.11 50000" &
```

Per cluster:

```sh
# fmt2
C=fmt2 CTX=admin@genprog-fmt2 MOUNT=kubernetes PORT=15071
CPS=10.65.67.45,10.65.67.44,10.65.67.46 WORKERS=10.65.67.47,10.65.67.48,10.65.67.49,10.65.67.50,10.65.67.51
# sea1
C=sea1 CTX=admin@sea1 MOUNT=kubernetes-sea1 PORT=15072 CPS=10.3.2.11,10.3.2.10,10.3.2.12 WORKERS=

t() { $TC --talosconfig infrastructure/talos/$C/clusterconfig/talosconfig -e 127.0.0.1:$PORT "$@"; }
NODES="${CPS//,/ } ${WORKERS//,/ }"; CP1=${CPS%%,*}
WFLAG=${WORKERS:+--worker-nodes $WORKERS}
ca_state() {   # per node: cluster.ca fingerprint and acceptedCAs count; no key material
  for n in $NODES; do
    t -n "$n" get mc v1alpha1 -o json | jq -r .spec |
      yq -r 'select(.version=="v1alpha1") | "\(.cluster.ca.crt) \(.cluster.acceptedCAs // [] | length)"' |
      while read -r crt acc; do
        printf '%s %s accepted=%s\n' "$n" "$(printf %s "$crt" | base64 -d | $OPENSSL x509 -noout -fingerprint -sha256 | cut -d= -f2)" "$acc"
      done
  done
}
```

## 1. Pre-checks and backups

```sh
t -n "$CPS" version --short | grep Tag                   # v1.14.6 everywhere
kubectl --context $CTX get nodes                           # all Ready
t -n $CP1 etcd members; t -n "$CPS" etcd status
fp infrastructure/talos/$C/kubernetes-ca.crt; ca_state     # same fingerprint everywhere, accepted=0
kubectl --context $CTX -n kube-system get secret --field-selector type=bootstrap.kubernetes.io/token   # kubelets re-bootstrap with it
kubectl --context $CTX get clusterrolebinding system-bootstrap-approve-node-client-csr system-bootstrap-node-renewal
kubectl --context $CTX get applications.argoproj.io -A --no-headers | awk '{print $3"/"$4}' | sort | uniq -c
kubectl --context $CTX get vaultstaticsecret -A --no-headers | wc -l
kubectl --context $CTX get clusters.postgresql.cnpg.io -A; kubectl --context $CTX get cephcluster -A
t -n $CP1 rotate-ca --dry-run=true --talos=false --kubernetes=true --with-docs=false --with-examples=false \
  --control-plane-nodes $CPS $WFLAG > $P/$C-dry.out 2>&1
grep -v -E '^\s*(crt|key):' $P/$C-dry.out; shred -u $P/$C-dry.out
```

Rotated on 2026-11-29: fmt2 took about 2.5 minutes and sea1 about 90 seconds,
with no node NotReady and no guest moved.

Backups and staged inputs (the first two hold the old CA key; keep them until
the run is closed, then shred):

```sh
t -n $CP1 etcd snapshot $P/$C-etcd-pre.db
for n in $NODES; do t -n $n get mc v1alpha1 -o json | jq -r .spec > $P/$C-mc-$n.yaml; done
kubectl --context $CTX -n vault get secret vault-auth -o jsonpath='{.data.token}' | base64 -d > $P/$C-reviewer.jwt
infrastructure/vault/k8s-auth-config.sh $MOUNT infrastructure/talos/$C/kubernetes-ca.crt $P/$C-reviewer.jwt   # plan only
```

Rehearse the Vault write with the unchanged CA (proves the reviewer JWT and
the script), then prove a fresh login:

```sh
infrastructure/vault/k8s-auth-config.sh $MOUNT infrastructure/talos/$C/kubernetes-ca.crt $P/$C-reviewer.jwt --apply
vso_login() {   # $1 = kubeconfig args; never prints the token
  kubectl $1 -n argocd create token vso-auth --audience vault --duration 10m > $P/$C-vso.jwt
  acc=$(bao write -field=token_accessor auth/$MOUNT/login role=k8s-read jwt=@$P/$C-vso.jwt) &&
    echo "login ok" && bao token revoke -accessor "$acc"
  shred -u $P/$C-vso.jwt
}
vso_login "--context $CTX"
```

sea1 only, also record the guests, plus barf BGP baselines for the VPN guests
(`.claude/skills/kubevirt-vms`) and Ceph `noout` if chosen
(`.claude/skills/talos-rolling-upgrades`, "Ceph CLI inside Rook mgr"):

```sh
kubectl --context $CTX get vmi -A -o json |
  jq -r '.items[] | "\(.metadata.namespace)/\(.metadata.name) \(.status.nodeName) \(.metadata.uid)"' > $P/sea1-vmi-pre.txt
```

## 2. Rotate

In tmux. Do not use the Cilium port-forward relay: it rides a kubelet that
restarts three times. `--talos`, `--kubernetes`, `--dry-run` and the docs/examples
flags all default to true (the last two rewrite every machine config with
comments): pass all of them.

```sh
t -n $CP1 rotate-ca --dry-run=false --talos=false --kubernetes=true --with-docs=false --with-examples=false \
  --control-plane-nodes $CPS $WFLAG > $P/$C-rotate.out 2>&1; echo "exit=$?"
# second pane: progress without keys
tail -f $P/$C-rotate.out | grep --line-buffered -v -E '^\s*(crt|key):'
```

As soon as "> Adding new Kubernetes CA as accepted..." appears (phase 1 costs a
kubelet restart per node: roughly 3–8 min on fmt2, 1–3 min on sea1), give Vault
both CAs, before phase 2 switches the apiserver certificates:

```sh
new_ca() { awk -v f="$2" '/^> New Kubernetes CA:/{s=1;next} s&&$1==f":"{print $2; exit}' "$1"; }
new_ca $P/$C-rotate.out crt | base64 -d > $P/$C-new-ca.crt; fp $P/$C-new-ca.crt
cat infrastructure/talos/$C/kubernetes-ca.crt $P/$C-new-ca.crt > $P/$C-ca-bundle.pem
infrastructure/vault/k8s-auth-config.sh $MOUNT $P/$C-ca-bundle.pem $P/$C-reviewer.jwt --apply
```

The plugin builds the stored config from each write alone: an omitted field is
reset and `token_reviewer_jwt` cannot be read back, so never run a bare
`bao write auth/$MOUNT/config kubernetes_ca_cert=...` (`bao patch` is not
supported on this path). The script re-sends every field, takes the JWT from a
file and checks `token_reviewer_jwt_set` afterwards. A PEM bundle is accepted
and standbys pick it up within 30 s. If this write is late only *new* VSO logins
fail: existing Vault tokens live up to 32 days and VaultStaticSecrets go stale
rather than being deleted.

From phase 2 on the old admin context fails TLS; watch with the new CA, which
`--certificate-authority` substitutes for the embedded one:

```sh
watch -n5 "kubectl --context $CTX --certificate-authority=$P/$C-new-ca.crt get nodes 2>&1"
```

**Abort criteria.** A node NotReady for more than 2 minutes: virt-launcher,
Rook and most pods tolerate `not-ready`/`unreachable` for 300 s, after which
they are deleted (a guest is killed, not migrated). rotate-ca waits forever for
a kubelet that never turns healthy: Ctrl-C and go to "Stopped half way".

## 3. Verify

```sh
tail -1 $P/$C-rotate.out                     # "Kubernetes CA rotation done"
ca_state                                     # new fingerprint on every node, accepted=0
t -n $CP1 kubeconfig $P/$C-admin.kubeconfig --force --merge=false   # break-glass, 1 h cert
KB="--kubeconfig $P/$C-admin.kubeconfig"
kubectl $KB auth whoami; kubectl $KB get nodes
kubectl $KB get csr                          # an approved node-client CSR per node
kubectl $KB -n kube-system get cm kube-root-ca.crt -o jsonpath='{.data.ca\.crt}' | $OPENSSL x509 -noout -fingerprint -sha256
kubectl $KB -n kube-system get cm extension-apiserver-authentication -o jsonpath='{.data.client-ca-file}' | grep -c BEGIN   # 2: see below
kubectl $KB -n kube-system get pods -l tier=control-plane
# the old system:masters cert must be refused, not merely fail TLS:
kubectl --context $CTX --certificate-authority=$P/$C-new-ca.crt get nodes   # error: You must be logged in to the server (Unauthorized)
```

kube-apiserver only ever merges into `extension-apiserver-authentication`, so
it still lists the old CA and extension API servers (KubeVirt's virt-api,
metrics-server) would keep trusting old client certs. Delete it; the apiserver
recreates it within seconds holding only the new CA:

```sh
kubectl $KB -n kube-system delete cm extension-apiserver-authentication
kubectl $KB -n kube-system get cm extension-apiserver-authentication -o jsonpath='{.data.client-ca-file}' | grep -c BEGIN   # 1
```

Then Vault with the new CA only, and a fresh login:

```sh
infrastructure/vault/k8s-auth-config.sh $MOUNT $P/$C-new-ca.crt $P/$C-reviewer.jwt --apply
vso_login "$KB"
```

## 4. Restart what does not reload the CA

Clients on client-go ≥ v0.36 using the in-cluster CA file recover by
themselves within about 5 min of `kube-root-ca.crt` changing: Cilium agent and
operator (v0.36.6, `rest.InClusterConfig` with the KubePrism host), KubeVirt
(v0.36.4), Rook (v0.37.2), ceph-csi (v0.36.3) and its operator, CNPG operator
and instance managers (v0.37.2), cert-manager, metallb/frr-k8s, multus (no kubeconfig in its daemon
config), external-dns, VictoriaMetrics operator, kube-state-metrics, traefik,
alloy, secrets-store-csi, mariadb/scylla operators, Tailscale operator. **Leave
these alone** unless the scan below flags them: restarting CNPG pods fails over
primaries, metallb/frr-k8s flaps VIPs, and virt-handler needs nothing (running
VMIs are untouched by control-plane restarts).

Restart, in this order (each rolling):

```sh
kubectl $KB -n kube-system rollout restart deploy/coredns && kubectl $KB -n kube-system rollout status deploy/coredns   # v0.35.4: stale answers until restarted
kubectl $KB -n reloader rollout restart deploy/reloader-reloader                       # v0.35.3
kubectl $KB -n local-path-storage rollout restart deploy/local-path-provisioner       # v0.33.2
kubectl $KB -n kube-system rollout restart deploy/metrics-server                       # sea1 only, v0.29.0
kubectl $KB -n vault rollout restart deploy/vault-secrets-operator-controller-manager   # fresh Vault logins on the new CA
kubectl $KB -n argocd get deploy,sts -o name | grep -E 'argocd-(application-controller|applicationset-controller|notifications-controller|server|repo-server|dex-server)' |
  xargs -n1 kubectl $KB -n argocd rollout restart   # still logging x509 nine minutes after the flip on fmt2
```

A handful of x509 lines from Cilium, alloy, metallb or a CNPG instance in the
first minutes are the tail of their own reload; rescan over a fresh minute
before restarting any of them.

Then scan for anything else still on the old CA:

```sh
kubectl $KB get pods -A --field-selector=status.phase=Running -o json |
  jq -r '.items[] | .metadata.namespace as $n | .metadata.name as $p | .spec.containers[].name | "\($n) \($p) \(.)"' |
  while read -r ns pod c; do
    kubectl $KB -n "$ns" logs "$pod" -c "$c" --since=20m 2>/dev/null |
      grep -q -E 'x509: certificate signed by unknown authority|certificate verify failed' && echo "$ns/$pod/$c"
  done
```

Restart the owner of each real hit (mTLS apps can match for unrelated
reasons). Last, the Tailscale proxies: their state-store client
(`kube/kubeclient`) reads `ca.crt` once at start and fails every Secret write
until restarted. Restart the other `ts-*` StatefulSets first and the connector
last: it is your own path, it has two replicas, and a rolling restart keeps one
primary.

The operator reverts a `rollout restart` of the two-replica connector after
one pod, so delete pods instead, one at a time, waiting for each to be Ready:

```sh
kubectl $KB -n tailscale-operator get pods -o name | grep ts- | grep -v connector |
  xargs -n1 kubectl $KB -n tailscale-operator delete --wait=true
kubectl $KB -n tailscale-operator delete pod <ts-connector-…-1>   # then -0 once -1 is Ready
```

Close with: all nodes Ready; ArgoCD counts equal the baseline; every
VaultStaticSecret Ready and VSO logs free of `permission denied`/`x509`; CNPG
clusters healthy with unchanged primaries (`kubectl get lease -A` holders).

sea1 additionally:

```sh
kubectl $KB get vmi -A -o json |
  jq -r '.items[] | "\(.metadata.namespace)/\(.metadata.name) \(.status.nodeName) \(.metadata.uid)"' | diff $P/sea1-vmi-pre.txt -   # empty
kubectl $KB -n ceph get cephcluster -o jsonpath='{.items[0].status.ceph.health}'      # HEALTH_OK
for n in sea1-k8s-0 sea1-k8s-1 sea1-k8s-2; do   # host-network v6 egress per node
  kubectl $KB -n kube-system debug node/$n -q --profile=netadmin --image=busybox:1.36 --attach -- \
    ping -6 -c2 -W2 2606:4700:4700::1111 >/dev/null && echo "$n v6 ok" || echo "$n V6 FAIL"
done
kubectl $KB -n kube-system get pods -o name | grep node-debugger | xargs -r kubectl $KB -n kube-system delete
```

No guest has to move: a kubelet restart leaves running containers alone. Do not
migrate guests for this; every move changes a node's br0 MAC
(`.claude/skills/talos-rolling-upgrades`). sea1's control-plane pods get the
`vault-proxy.catgirls.dev` hosts entry only from the kubelet's copy of
`/etc/hosts`; the rotation restarts every kubelet, so check vkube afterwards and
read the apiserver container's `/etc/hosts` if logins are `Unauthorized`
(`.claude/skills/vkube`).

## 5. Repo, sops, local kubeconfigs

```sh
grep -q 'PRIVATE KEY' $P/$C-new-ca.crt || cp $P/$C-new-ca.crt infrastructure/talos/$C/kubernetes-ca.crt
vkube kubeconfig $C admin; vkube kubeconfig $C view
kubectl --context vkube-admin@$C auth whoami; kubectl --context vkube-view@$C get ns >/dev/null

python3 -I infrastructure/vault/vault-connect-proxy.py & PROXY=$!
export HTTPS_PROXY=http://127.0.0.1:15079 NO_PROXY=factory.talos.dev
f=infrastructure/talos/$C/talsecret.sops.yaml
new_ca $P/$C-rotate.out crt | sed 's/.*/"&"/' | sops set --value-stdin $f '["certs"]["k8s"]["crt"]'
new_ca $P/$C-rotate.out key | sed 's/.*/"&"/' | sops set --value-stdin $f '["certs"]["k8s"]["key"]'
# talsecret == live, comparing hashes only
sops decrypt --extract '["certs"]["k8s"]["key"]' $f | tr -d '\n' | sha256sum
t -n $CP1 get mc v1alpha1 -o json | jq -r .spec | yq -r 'select(.version=="v1alpha1") | .cluster.ca.key' | tr -d '\n' | sha256sum
cp infrastructure/talos/$C/clusterconfig/talosconfig $P/$C-talosconfig.bak   # talhelper rewrites it
(cd infrastructure/talos && just gen $C)                        # runs check-ca.sh
(cd infrastructure/talos/$C && talhelper gencommand apply --extra-flags="--dry-run -e 127.0.0.1:$PORT" | bash) > $P/$C-gen-diff.txt 2>&1
grep -E '^[-+]' $P/$C-gen-diff.txt | grep -c -E 'crt:|key:|acceptedCAs'   # 0; review the rest privately
kill $PROXY; unset HTTPS_PROXY NO_PROXY
git add infrastructure/talos/$C/kubernetes-ca.crt infrastructure/talos/$C/talsecret.sops.yaml   # one commit per cluster
```

sops dials the `vault_address` stored in the file
(`https://vault-proxy.catgirls.dev:8200`) and ignores `VAULT_ADDR`. That name is
gated from here while the same listener answers on 10.65.67.27:8200, and sops
honours `HTTPS_PROXY`: hence the CONNECT proxy. talhelper also calls the image
factory: hence `NO_PROXY`.

The trap this closes: a talsecret still holding the old CA makes the next
`talhelper genconfig` + apply put the old CA back and re-trust every revoked
cert. Updating `kubernetes-ca.crt` first arms `check-ca.sh`, which `just gen/diff/apply`
run, so a stale talsecret fails loudly. A plain `talosctl apply-config` of an
old generated file is not guarded: delete any `clusterconfig/*.yaml` from before
the rotation.

The default kubeconfig context stops working at phase 2 along with every
script that relies on it; switch to `vkube-admin@<cluster>` once vkube has
been re-pointed. Unset `HTTPS_PROXY` before running kubectl again.

Local cleanup: drop the `admin@genprog-fmt2`, `admin@sea1` and expired `sea1`
(`erin-sea1-admin`) users and contexts from `~/.kube/config`; delete
`~/.kube/config.bak-2026-11-28*` (they hold the 1-year admin cert) and the
expired `infrastructure/talos/*/clusterconfig/kubeconfig` (`just kubeconfig`
mints 1 h certs). When both clusters are closed:
`shred -u $P/*-rotate.out $P/*-reviewer.jwt $P/*-admin.kubeconfig $P/*-gen-diff.txt`,
and later the pre-rotation backups.

## Stopped half way

rotate-ca keeps no state, and re-running it mints a *third* CA. Each node's
config change is atomic: read where every node is with `ca_state` and the last
"> ..." line of `$P/$C-rotate.out`, which also holds both CAs' crt/key. The
patches below are strategic-merge files in `$P` (lists append, `$patch: delete`
removes a field), applied one node at a time with
`t -n <node> patch mc --mode=no-reboot -p @$P/<file> --dry-run`, then without
`--dry-run`, waiting for kubelet and node Ready before the next node.

| Stopped in | State | Forward | Back |
|---|---|---|---|
| phase 1 | some nodes also accept new | `cluster: {acceptedCAs: [{crt: <new>}]}` on the rest, then phase 2 | `apply-config --mode=no-reboot -f $P/$C-mc-<node>.yaml` on the patched nodes |
| phase 2 | mixed issuing CA, old accepted everywhere | CPs `cluster: {ca: {crt: <new>, key: <newkey>}, acceptedCAs: [{crt: <old>}]}`, workers without `key`; then phase 3 | apply the backups to every node; `kube-root-ca.crt` flips back, redo step 4 |
| phase 3 | some nodes no longer accept old | `cluster: {acceptedCAs: {$patch: delete}}` on the rest | only by re-trusting the old CA (backups): defeats the purpose |

Before dropping the old CA by hand, every control plane must run
kube-apiserver, kcm and scheduler Ready on new-CA secrets (what v1.14.6 waits
for). Afterwards `ca_state` must show the new fingerprint and `accepted=0` on
every node. Vault gets the bundle while both CAs are in play and the single
issuing CA afterwards. Last resort: `$P/$C-etcd-pre.db` (rolls cluster state back too).

## Blast radius

- Every certificate the old CA issued stops authenticating: both 1-year
  `system:masters` admin certs, all `talosctl kubeconfig` output, CSR-API certs
  (none outstanding; approved CSRs are garbage-collected, so past issuance
  cannot be enumerated), kubelet client certs (reissued automatically).
- Every kubeconfig embedding the old CA (any copy, vkube contexts) fails TLS
  from phase 2 until rewritten.
- Kubelets restart 3× per node: exec/logs/port-forward and probes pause for
  tens of seconds each time; no container restarts.
- kube-apiserver, kcm and scheduler restart several times per control plane.
  The API stays up through the others, but this desktop resolves each
  endpoint to one control plane (kube.generalprogramming.org → 10.65.67.45,
  kube.sea1.generalprogramming.org → 10.3.2.10), so kubectl here blips whenever
  that one restarts.
- From phase 2 until they reload or restart, in-cluster API clients get
  `x509: unknown authority`: controllers stop reconciling for up to ~5 min
  (client-go ≥ 0.36) or until restarted (CoreDNS serves stale records, Tailscale
  proxies cannot persist state). Datapath, running pods, Postgres, Ceph I/O and
  guests keep running. CNPG primaries are not restarted for API loss alone while
  a replica answers (primary isolation needs both).
- Irreversible: the revocation (undoing it means re-trusting the old CA), any
  failover or restart from step 4. Nothing here un-leaks the other keys in the
  secrets bundle.
