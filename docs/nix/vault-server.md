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
| LDAP login | not part of OpenBao since 2.7: plugin `nix/pkgs/openbao-auth-ldap.nix` |

## Signing in

People sign in through authentik (`terraform/auth/openbao_oidc.tf`):

```sh
bao login -method=oidc   # browser on this machine
# no browser here: open the printed link anywhere that reaches 10.3.2.24
bao login -method=oidc role=headless callbackmode=direct skip_browser=true
```

In a browser: https://10.3.2.24:8200/ui/, method OIDC. authentik group `admins`
gives the policies `access-cluster-secrets`, `admins` and `ops`; `superadmins`
gives `superadmin`. Anyone outside both groups is refused. Machines keep
AppRole and Kubernetes logins, which do not involve authentik.

### When authentik is down

Tokens already issued keep working (768h), and so do all machine logins. For a
new admin token, use the break-glass account; its password is in the owner's
password manager:

```sh
bao login -method=userpass username=break-glass   # asks for the password, token lasts 1h
```

Every login raises the alert `OpenBaoBreakGlassUsed`. To set or change the
password, copy a random one, save it in the password manager, then:

```sh
openssl rand -base64 33 | tr -d '\n' | pbcopy
pbpaste | bao write auth/userpass/users/break-glass password=- token_policies=superadmin token_ttl=1h token_max_ttl=1h
```

Without that password it takes root on a node (your own SSH key, not `vssh`,
which needs a token) and three of the five recovery shares:

```sh
A=https://127.0.0.1:8210/v1/sys/generate-root   # loopback only; :8200 refuses this
curl -s --cacert $VAULT_CACERT -X PUT $A/attempt -d '{}'    # note nonce and otp
read -rs K; curl -s --cacert $VAULT_CACERT -X PUT $A/update -d @- <<<"{\"nonce\":\"<nonce>\",\"key\":\"$K\"}"   # once per share
python3 -c 'import base64,sys; e,o=sys.argv[1:]; print("".join(chr(a^ord(b)) for a,b in zip(base64.b64decode(e+"=="),o)))' <encoded_root_token> <otp>
```

`bao operator generate-root` cannot do this: it asks an endpoint that needs a
token.
Revoke that token afterwards (`bao token revoke -self`).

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
- Read the release notes for every version in between. A plugin that leaves the
  binary (LDAP did in 2.7) needs a package, and its mount needs
  `bao auth tune -plugin-version=...` before it answers.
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
