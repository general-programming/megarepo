# oci-app-arm64-1 (Oracle Cloud, Ashburn)

A1 ARM instance running the transit Vault that unseals `sea1-vault-0` and
`sea420-vault-0`, plus VictoriaMetrics and the ArchiveBot stream reader.
Config: `nix/machines/oci-app-arm64-1`.

**Never terminate the instance, and do not resize it.** Oracle halved the free
A1 allowance in 2026; this one was still billed under the old allowance in
2026-11. What moves it to the new one is unknown.

## Disks

| Disk | Holds |
| --- | --- |
| Boot, 128 GB | the OS only; disposable |
| `oci-app-arm64-1-data`, 72 GB, label `oci-data`, mounted at `/data` | everything that matters |

Together they use all 200 GB of the free allowance.

| Path | Notes |
| --- | --- |
| `/data/vault` | Lose this and the main Vault cannot unseal after a restart |
| `/data/tailscale` | Node identity. The voters dial this node's tailnet IP |
| `/data/victoriametrics` | 12 months of retention |
| `/data/images` | The stream reader's only copy, and the retired tracker reader's; their source left the repo in `d456b49e` |
| `/data/ubuntu-archive` | `/etc`, `/root`, `/home`, `/opt` and Docker volumes from the Ubuntu install |

## Vault

It unseals through OCI KMS as the instance itself, so its data only opens on
this instance. The voters stay unsealed while it is down, but cannot unseal
after a restart until it is back: never reboot it and a voter together.

```sh
VAULT_ADDR=https://127.0.0.1:8200 VAULT_SKIP_VERIFY=1 vault status
```

## Reinstalling

`disko.nix` names the boot disk by WWN and leaves the data volume out, so a
reinstall keeps `/data`. A replaced boot volume has a new WWN; update it first.
Stop `vault` and `victoriametrics` and unmount `/data` before a kexec.

Without a network, use an OCI instance console connection (`ttyAMA0`).

The first reboot out of a kexec installer hung, and OCI's `RESET` then sat in
`STOPPING` for 26 minutes before it powered on by itself. Wait it out. Pending
console-history captures block instance actions, so do not start one first.

Test Vault as the `vault` user, not root: it refuses to unseal when it cannot
write its audit log, `/var/log/vault/audit.log`.
