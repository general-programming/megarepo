# Fleet security upgrades: outstanding

What is still unpatched from the fleet kernel/package round. Everything not
listed here is done (both Talos clusters, the IPA replicas on fmt2/sea1,
`freepbx`, `dma-colo-erin-00`, the desktop) or moot (`sea1-hv-*` were
replaced by the bare-metal Talos nodes). Re-read live state
before each window; versions drift.

The driver is CVE-2026-99999 (IPv4 checksum validation, PwnEscape chain).
Fix floors: upstream 6.18.57 / 6.12.113 / 6.6.159 / 6.1.190; Proxmox
`proxmox-kernel-7.0.14-24-pve` or later
([vendor statement](https://forum.proxmox.com/threads/cve-2026-99999-or-the-vercel-kvm-zero-day.187089/)).

## fmt2 Proxmox hosts

All five `fmt2-hv-14-07-52-100..104` still boot `7.0.0-3-pve` (pve-manager
9.1.9) with 300+ pending packages. apt already offers `proxmox-kernel-7.0`
7.0.14-31 and pve-manager 9.3.1; nothing is installed. The `vault-proxy`
LXC (CT120) shares the host kernel, so it stays exposed until host101 reboots.

- [ ] Per host, before installing: `pveversion -v`, candidate kernel, apt
      sources/holds, ESP free space, ZFS pool health, DKMS status, guest
      backups, migration feasibility. Use the PVE repos, never a Debian kernel.
      Keep a known-good boot entry; do not upgrade ZFS feature flags.
- [ ] One host out at a time (cluster `gp-fmt2-v2`: 5 votes, quorum 3).
      Evacuate, patch, reboot, validate, then the next.
- [ ] Preserve the spread: Talos CP0/1/2 on host100/101/102, Vault
      00/01/02 on host100/101/103, CT120 on host101. Never gather an etcd or
      Vault quorum onto one host, and do not take host101 (Vault01 + CT120,
      the Vault front door) while another Vault member is down.
- [ ] host104 carries `dma-colo-fmt2-00`, `fmt2-vpn-spine-2` and
      `fmt2-k8s-node-4` — not an empty canary.
- [ ] Running guests need a full stop/start to pick up the new QEMU; a live
      migration or guest reboot does not replace the process.

## Other hosts

- [ ] **`sea1-core`** (NixOS, KubeVirt guest) still runs 6.18.38, below the
      6.18.57 floor. Deploy a closure on the current LTS and reboot; it also
      runs the Salt master and site DNS/DHCP, so confirm a fallback resolver
      first. See [comin deploys](nix/gitops.md).
- [ ] **`fmt2-core-0`** has pending updates and `/run/reboot-required`.
      Patch it only if [its retirement](fmt2/fmt2-core-0-retirement.md) will
      not finish first; protect the TACACS+ and OOB paths it still carries.
- [ ] **`tmpim`** (10gbe, KubeVirt on sea1) still runs Debian
      `7.1.3+deb14-amd64`; the 7.1 line has no upstream fix. Identify the
      actual apt suite before choosing packages; its CephFS mounts and
      Tailscale exit node pause during the reboot.
- [ ] **`fmt2-vault-00/01/02`** — OS unknown: no QEMU guest agent, host keys
      not trusted. Establish OS and access, then patch followers one at a
      time, transfer leadership, patch the former leader; keep two healthy
      unsealed members throughout.

## Not yet verified

No version could be read for these; each needs access first, then the
normal vendor update path.

- Hypervisors: `sea420-hv-2`, `sea69-hv-puppy` (management unreachable),
  `sea420-hv-egg-irl`, `laserjet` (no trusted host key),
  `ursula.oak.en0.io` (CIMC only). `sea420-core` is an LXC and inherits its
  parent's kernel; it and `sea420-ipa-1` were unreachable too.
- Guests: `gameservers`, `wob-app-cream`, `snakeroom-temp`, `tmpim-beer`,
  `dma-colo-fmt2-00`, the fmt2 and sea1 VyOS VPN routers and
  `fmt2-vpn-client-1` (one redundant peer at a time; the client has no mate),
  and the tenant guests (obw, linuxgemini, opl, Zephy, brianna) —
  coordinate with each owner.
- Stopped fmt2 guests (`fmt2-netboot`, `opl-vods`, and nine with no NetBox
  record) need a patch-before-start gate, not a boot. `router-portland` is
  decommissioning in NetBox but running: confirm its role before touching it.

## Done means

Running kernel and exact package/closure verified after reboot, no new failed
units, service probes pass, cluster/storage redundancy back to baseline. An
emergency rollback to a vulnerable kernel reopens the item.
