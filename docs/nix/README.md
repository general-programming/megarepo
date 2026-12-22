# NixOS infrastructure

The NixOS estate lives in [`nix/`](../../nix/) as a single flake. Machines are
defined under `nix/machines/<name>/`, share [`nix/machines/base.nix`](../../nix/machines/base.nix),
and pull reusable pieces from `nix/modules/` via the `self.lib.nixosModule`
helper. Per-machine constants (machine IDs, ports) live in
`nix/vars/machines.nix`.

We run [Lix](https://lix.systems) instead of upstream Nix on all machines.

Current machines:

| Machine | Role |
| --- | --- |
| `sea1-core` | sea1 core services host |
| `sea420-core` | sea420 core services host |
| `sea1-vault-0`, `sea420-vault-0` | Vault raft voters (`docs/nix/vault-server.md`) |
| `oci-app-arm64-1` | Oracle Cloud A1: unseals the voters, metrics (`docs/nix/oci-app-arm64-1.md`) |
| `proxmox` | hypervisor |

## Pages

- [Deploys (GitOps)](gitops.md) — how changes reach machines via comin
- [Binary cache](cache.md) — the self-hosted Attic cache and `just build_cache`
- [Machine lifecycle](machines.md) — provisioning, rebuilding, and rekeying
