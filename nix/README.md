# nix

NixOS flake configs for general-programming machines. Imported from
[general-programming/nixos](https://github.com/general-programming/nixos)
with history via `git subtree`.

## Machines

| Name             | Role                                                   |
| ---------------- | ------------------------------------------------------ |
| `proxmox`        | Base Proxmox VM template                               |
| `sea1-core`      | Core VM in sea1 (DNS, consul, ZFS mirror)              |

## Usage

All commands run from this directory (or use `./nix#<machine>` from the repo root).

```bash
# Evaluate every machine, then run the flake's checks
just evaluate
nix flake check

# Build a machine without switching
nix build .#nixosConfigurations.sea1-core.config.system.build.toplevel

# Deploy a machine
nix run 'nixpkgs#nixos-rebuild' -- --flake .#sea1-core --target-host root@<host> switch
```

GitOps via [comin](https://github.com/nlewo/comin) is wired in
`modules/gitops.nix` (pulls this repo, subdir `nix`) but currently disabled on
all machines.
