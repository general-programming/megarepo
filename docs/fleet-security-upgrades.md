# Fleet security upgrades: outstanding

What is still unpatched from the fleet kernel/package round. Everything not
listed here is done (the sea1 Talos cluster, the sea1 IPA replica,
`freepbx`, `dma-colo-erin-00`, the desktop) or moot (`sea1-hv-*` were
replaced by the bare-metal Talos nodes). Re-read live state
before each window; versions drift.

The driver is CVE-2026-99999 (IPv4 checksum validation, PwnEscape chain).
Fix floors: upstream 6.18.57 / 6.12.113 / 6.6.159 / 6.1.190; Proxmox
`proxmox-kernel-7.0.14-24-pve` or later
([vendor statement](https://forum.proxmox.com/threads/cve-2026-99999-or-the-vercel-kvm-zero-day.187089/)).

## Other hosts

- [ ] **`sea1-core`** (NixOS, KubeVirt guest) still runs 6.18.38, below the
      6.18.57 floor. Deploy a closure on the current LTS and reboot; it also
      runs the Salt master and site DNS/DHCP, so confirm a fallback resolver
      first. See [comin deploys](nix/gitops.md).
- [ ] **`tmpim`** (10gbe, KubeVirt on sea1) still runs Debian
      `7.1.3+deb14-amd64`; the 7.1 line has no upstream fix. Identify the
      actual apt suite before choosing packages; its CephFS mounts and
      Tailscale exit node pause during the reboot.

## Not yet verified

No version could be read for these; each needs access first, then the
normal vendor update path.

- Hypervisors: `sea420-hv-2`, `sea69-hv-puppy` (management unreachable),
  `sea420-hv-egg-irl`, `laserjet` (no trusted host key),
  `ursula.oak.en0.io` (CIMC only). `sea420-core` is an LXC and inherits its
  parent's kernel; it and `sea420-ipa-1` were unreachable too.
- Guests: `gameservers`, `wob-app-cream`, `snakeroom-temp`, `tmpim-beer`,
  the sea1 VyOS VPN routers (one redundant peer at a time), and the tenant guests (obw, linuxgemini, opl, Zephy, brianna) —
  coordinate with each owner.

## Done means

Running kernel and exact package/closure verified after reboot, no new failed
units, service probes pass, cluster/storage redundancy back to baseline. An
emergency rollback to a vulnerable kernel reopens the item.
