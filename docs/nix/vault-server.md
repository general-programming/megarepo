# OpenBao servers (sea1-vault-0, sea420-vault-0)

OpenBao runs as NixOS raft voters, one per site: `nix/machines/sea1-vault-0`
(KubeVirt, 10.3.2.24) and `nix/machines/sea420-vault-0` (Proxmox on
sea420-hv-2, 10.3.0.24), module `nix/modules/vault-server`. Until 2026-12-29
this was HashiCorp Vault 2.2.2; host names, addresses, mounts and `VAULT_*`
variables kept their names, and clients did not change.

**Two voters tolerate no failure.** Quorum is 2 of 2: one node down, or the
link between the sites, stops OpenBao at both. Add a third voter to change that;
never restart or reboot both together.

## How the pieces fit

| Piece | Where it comes from |
| --- | --- |
| Listener cert | self-signed per node, public half in `nix/modules/vault-server/certs/<node>.crt`, key seeded to `/var/lib/openbao/tls/key.pem` |
| Trust | every `.crt` in that directory, concatenated: nodes and clients pin exactly those certificates. No CA, so no CA key to lose |
| Front name | every node's cert carries `vault-proxy.catgirls.dev`; point the name at the local node, standbys forward to the leader |
| Raft peers | LAN addresses, `retry_join` verified against the pinned bundle |
| Seal | transit, stanza in the seeded `/var/lib/openbao/seal.hcl`; the provider is only reachable over the tailnet |
| Package | flake input `nixpkgs-openbao`, separate from the fleet's nixpkgs: `nix flake update nixpkgs-openbao`, merge, then restart one node at a time |
| LDAP login | not part of OpenBao since 2.7: plugin `nix/pkgs/openbao-auth-ldap.nix`, version and hashes in that file. The mount follows the installed version (`terraform/auth/openbao_ldap.tf`) |

## Signing in

**authentik is the normal way in** (`terraform/auth/openbao_oidc.tf`):

```sh
bao login -method=oidc   # browser on this machine
# no browser here: open the printed link anywhere that reaches 10.3.2.24
bao login -method=oidc role=headless callbackmode=direct skip_browser=true
```

In a browser: https://10.3.2.24:8200/ui/, method OIDC. authentik group `admins`
gives the policies `access-cluster-secrets`, `admins` and `ops`; `superadmins`
gives `superadmin`. Anyone outside both groups is refused. Machines keep
AppRole and Kubernetes logins, which do not involve authentik.

LDAP is the second way in, for good, and gives the same rights through the
FreeIPA groups `admins` and `superadmins`.

### When authentik is down

Tokens already issued keep working (768h), and so do all machine logins. For a
new one, sign in with the FreeIPA password. FreeIPA (`sea1-ipa`) does not need
authentik, but it also runs on sea1:

```sh
bao login -method=ldap username=erin   # the `bao` from nepeat/nepeat; `vault-login erin` in this devenv
```

In a browser: https://10.3.2.24:8200/ui/, Other, method LDAP.

### When FreeIPA is down too

This makes a root token from three of the five recovery shares. Log in as root
on a node with your own SSH key (`ssh root@10.3.2.24`; `vssh` needs a token),
paste the whole block, then enter one share after the other. Nothing you enter
is shown, and neither is the token.

```sh
root_token() {
  local url=https://127.0.0.1:8210/v1/sys/generate-root   # loopback only; :8200 refuses this
  local reply nonce otp share sealed i byte token=
  api() { curl -sS --cacert "$VAULT_CACERT" "$@"; }
  reply=$(api -X PUT -d '{}' $url/attempt)
  nonce=$(printf %s "$reply" | jq -r '.nonce // empty')
  otp=$(printf %s "$reply" | jq -r '.otp // empty')
  if [ -z "$otp" ]; then
    echo "not started: $reply"
    echo "to drop an unfinished attempt: curl --cacert \$VAULT_CACERT -X DELETE $url/attempt"
    return 1
  fi
  while :; do
    read -rsp "recovery share: " share </dev/tty; echo
    reply=$(printf %s "$share" | tr -d '[:space:]' \
      | jq -Rc --arg n "$nonce" '{nonce: $n, key: .}' | api -X PUT -d @- $url/update)
    if [ "$(printf %s "$reply" | jq -r 'has("errors")')" = true ]; then
      printf %s "$reply" | jq -r '.errors[]'
      case $reply in *"already been provided"*|*"valid hex"*) echo "try another"; continue ;; esac
      api -X DELETE $url/attempt
      echo "stopped, nothing was made"
      return 1
    fi
    printf %s "$reply" | jq -r '"\(.progress) of \(.required)"'
    [ "$(printf %s "$reply" | jq -r .complete)" = true ] && break
  done
  sealed=$(printf %s "$reply" | jq -r .encoded_root_token)
  while [ $((${#sealed} % 4)) -ne 0 ]; do sealed+==; done
  i=0
  for byte in $(printf %s "$sealed" | base64 -d | od -An -v -tu1); do
    printf -v byte '\\x%02x' $((byte ^ $(printf %d "'${otp:i:1}")))
    printf -v byte "$byte"; token+=$byte; i=$((i + 1))
  done
  export VAULT_TOKEN=$token
  echo "signed in here as: $(bao token lookup -field=policies)"
}
root_token
```

It ends with `signed in here as: [root]`, and `bao` in that shell has full
rights. When you are done, or if you only wanted to test the shares:

```sh
bao token revoke -self && unset VAULT_TOKEN
```

## Snapshots

Each node takes a raft snapshot every night (`openbao-snapshot.timer`) and
keeps the last 14 in `/var/lib/openbao-snapshots`. Its AppRole,
`openbao-snapshot`, can take a snapshot and nothing else; a new node gets the
credentials with `just snapshot-key <machine>`. The alert `OpenBaoSnapshotStale`
fires when a node's newest snapshot is older than two days.

Both copies sit on the nodes themselves, so they cover a bad write or a lost
node, not the loss of both.

A snapshot opens only with the seal key it was taken under, the `autounseal`
key on oci-app-arm64-1. The recovery shares do not replace that key. To restore
one into this cluster:

```sh
bao operator raft snapshot restore <file>   # -force into a freshly initialized server with the same seal
```

Everything written after the snapshot is gone afterwards, tokens included.

## Going back to HashiCorp Vault

`/var/lib/vault` still holds Vault's storage as it was at the cutover, and
`vault.service` is installed but never starts by itself. OpenBao works on its
own copy in `/var/lib/openbao`. To go back:

1. Export what was written since the cutover, while OpenBao still runs:
   `infrastructure/vault/kv-replay.py export 2026-12-30T03:05:30Z /dev/shm/replay.json`
   (the time of the cutover).
   The file holds secret values; keep it on tmpfs and delete it afterwards.
2. On both nodes `systemctl stop openbao`, then on both `systemctl start vault`.
   Never run the two servers at the same time.
3. `infrastructure/vault/kv-replay.py import /dev/shm/replay.json` against Vault.
4. Make it permanent by reverting the commit, or the next reboot starts OpenBao.

The replay covers KV only. Policies and roles come back with `setup.sh` and
Terraform; certificates issued in between stay valid but are missing from
Vault's list; tokens issued by OpenBao stop working and clients log in again. Restart
`vault-secrets-operator-controller-manager` on sea1, which caches its login.

## Certificates

- Pinned certs last ten years and are not rotated. To replace one, run
  `just vault-cert` again, commit, let every node and client pick up the new
  bundle, then swap the key and `systemctl reload openbao`.
- Adding or removing a `.crt` changes what every node trusts; a node reads
  the new bundle for `retry_join` only on a restart.
- `vaultServer.pki.enable` switches a node to a 90-day cert from
  `pki_internal`, renewed by its own vault-agent
  (`terraform/auth/approle_vault_server.tf`, not applied). Off because that
  intermediate **expires 2027-06-12** and renewing it needs the root CA key,
  which is on the missing HSM.

## Outside access

Tailscale first: both nodes are on the tailnet and `:8200` answers there.

Without it, `vault-proxy.catgirls.dev:8443` (`vaultServer.inletPort`) is the
only port the site edges forward. It refuses the TLS handshake unless the
client presents a certificate from `modules/vault-server/client-ca.crt`; Vault
auth still applies after that. The CA key lives outside the repo
(`~/nocloud/hsm/vault-client-ca`), and there is no CRL: to revoke, replace the
CA and restart each node.

```sh
just vault-client-cert <name> ~/nocloud/hsm/vault-client-ca
export VAULT_ADDR=https://vault-proxy.catgirls.dev:8443 \
  VAULT_CLIENT_CERT=.../clients/<name>.crt VAULT_CLIENT_KEY=.../clients/<name>.key
```

Inside sea1 and sea420 the site resolver answers that name with the local node.

| Public address | Edge | Forward | Managed by |
|---|---|---|---|
| 199.255.18.162:8443 | sea1-vpn-leaf-1 | 10.3.2.24:8443 | barf `port_forwards` (`VaultInlet`) |
| 209.251.245.109:8443 | sea420-acc-v-hv2 | 10.3.0.24:8443 | hand-added RouterOS dstnat rule; barf has no RouterOS NAT model |

The RouterOS rule matches the public destination address, so the router's own
REST API on 10.3.0.1:8443 is untouched. Public DNS for the name is a
hand-maintained Cloudflare A-set holding both addresses.

## Provisioning a node

```sh
cd nix
just vault-cert sea420-vault-0 /safe/place/sea420-vault-0.key   # then commit the .crt
just provision-vault sea420-vault-0 <installer-ip> /safe/place/sea420-vault-0.key /path/seal.hcl /path/tailscale-authkey
```

`seal.hcl` is the `seal "transit" { ... }` stanza with its token. Use the
provider's tailnet IP in `address`, not its MagicDNS name, to keep DNS off the
unseal path. The node then boots, joins the tailnet, unseals, `retry_join`s its
peer and receives a raft snapshot.

Create `/var/lib/openbao/data` on the node first: `openbao.service` does not
start without it, so that a node never comes up empty on the clients' address.

Before moving on: `bao operator raft list-peers` shows it as a voter, and
`curl --cacert <bundle> https://<node>:8200/v1/sys/health` verifies.

## Joining an existing cluster

`retry_join` verifies the leader's certificate against the pinned bundle, so
the cluster being joined must serve certs that are in `certs/`. Add the old
nodes to `vaultServer.peers` for the join, and drop both once they are removed.

## Upgrading

Joining newer nodes and retiring the old ones is a rolling upgrade, and the
same rules apply:

- Snapshot first, stored off the cluster:
  `bao operator raft snapshot save pre-upgrade.snap`. Rollback is a restore
  of that snapshot onto the old version; there is no in-place downgrade.
- Followers first. Once a newer node has been leader, an older one must never
  lead again, so stop the old nodes for good rather than stepping down to them.
- Do not `step-down` during an upgrade; shut the active node down cleanly.
- Read the release notes for every version in between.
- LDAP is a separate plugin, and a mount that names a version the server does
  not have answers `permission denied` with no other sign. The mount is set to
  `latest` for that reason; never tune it to a fixed version. The flake check
  `openbao-ldap-plugin` starts the pinned OpenBao with the pinned plugin, so a
  pair that does not work fails in CI.
- To update the plugin, change `version` and both hashes in
  `nix/pkgs/openbao-auth-ldap.nix`. Releases: openbao/openbao-plugins, tags
  `auth-ldap-v*`.
- After each restarted node, ask LDAP through that node. The user does not exist
  on purpose:

  ```sh
  curl -s --cacert $BAO_CACERT -d '{"password":"x"}' https://<node>:8200/v1/auth/ldap/login/no-such-user
  ```

  Good: `ldap operation failed: failed to bind as user`. `permission denied`
  means the plugin did not load; a connection error means FreeIPA is down.
- A policy with a key that OpenBao does not know fails as a whole, and every
  token that carries it gets errors. Vault's `subscribe_event_types` was one.

## Changing config

`services.openbao` sets `restartIfChanged = false`, so a comin activation never
restarts it. A config or package change takes effect on a deliberate
`systemctl restart openbao`: one node, wait for `list-peers` to show it healthy,
then the other.

## Traps

- The raft snapshot is the only backup of `sops/keys/firstkey`, which is not
  exportable and decrypts the repo's sops files, Talos secrets included.
- OpenBao has real namespaces. A client that sends one, which Vault's community
  edition ignored, gets `404 namespace not found`. Everything here is in the
  root namespace, so never set one.
- `gpTailscale` cannot be used here: it gets its key from Vault, and Vault
  needs the tailnet to unseal.
- The seeded files are planted as root by nixos-anywhere; the unit hands them
  to `openbao` on every start.
