# Vault servers (sea1-vault-0, sea420-vault-0)

Vault runs as NixOS raft voters, one per site: `nix/machines/sea1-vault-0`
(KubeVirt, 10.3.2.24) and `nix/machines/sea420-vault-0` (Proxmox on
sea420-hv-2, 10.3.0.24), module `nix/modules/vault-server`.

**Two voters tolerate no failure.** Quorum is 2 of 2: one node down, or the
link between the sites, stops Vault at both. Add a third voter to change that;
never restart or reboot both together.

## How the pieces fit

| Piece | Where it comes from |
| --- | --- |
| Listener cert | self-signed per node, public half in `nix/modules/vault-server/certs/<node>.crt`, key seeded to `/var/lib/vault/tls/key.pem` |
| Trust | every `.crt` in that directory, concatenated: nodes and clients pin exactly those certificates. No CA, so no CA key to lose |
| Front name | every node's cert carries `vault-proxy.catgirls.dev`; point the name at the local node, standbys forward to the leader |
| Raft peers | LAN addresses, `retry_join` verified against the pinned bundle |
| Seal | transit, stanza in the seeded `/var/lib/vault/seal.hcl`; the provider is only reachable over the tailnet |

## Certificates

- Pinned certs last ten years and are not rotated. To replace one, run
  `just vault-cert` again, commit, let every node and client pick up the new
  bundle, then swap the key and `systemctl reload vault`.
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

Before moving on: `vault operator raft list-peers` shows it as a voter, and
`curl --cacert <bundle> https://<node>:8200/v1/sys/health` verifies.

## Joining an existing cluster

`retry_join` verifies the leader's certificate against the pinned bundle, so
the cluster being joined must serve certs that are in `certs/`. Add the old
nodes to `vaultServer.peers` for the join, and drop both once they are removed.

## Upgrading

Joining newer nodes and retiring the old ones is a rolling upgrade, and the
same rules apply:

- Snapshot first, stored off the cluster:
  `vault operator raft snapshot save pre-upgrade.snap`. Rollback is a restore
  of that snapshot onto the old version; there is no in-place downgrade.
- Followers first. Once a newer node has been leader, an older one must never
  lead again, so stop the old nodes for good rather than stepping down to them.
- Do not `step-down` during an upgrade; shut the active node down cleanly.
- Read "important changes" for every version in between. 2.0 → 2.2 needs an
  audit of: policies or role names with capitals (deny rules on them fail
  **open**), policy names containing `.`, plugins registered outside
  `plugin_directory`, and `sudo` on `sys/mounts/auth/+/tune` for Terraform's token.

## Changing config

`services.vault` sets `restartIfChanged = false`, so a comin activation never
restarts Vault. A config or package change takes effect on a deliberate
`systemctl restart vault`: one node, wait for `list-peers` to show it healthy,
then the other.

## Traps

- The raft snapshot is the only backup of `sops/keys/firstkey`, which is not
  exportable and decrypts the repo's sops files, Talos secrets included.
- `gpTailscale` cannot be used here: it gets its key from Vault, and Vault
  needs the tailnet to unseal.
- The seeded files are planted as root by nixos-anywhere; tmpfiles hands
  `seal.hcl` and the TLS key to `vault` on boot.
