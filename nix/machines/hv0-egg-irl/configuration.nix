# hv0-egg-irl: Dell PowerEdge R620, reimaged from Proxmox VE to NixOS.
#
# Is sea21-hv-egg-irl in projects/barf/network.yml. barf cannot deploy to it,
# so ./bird/genprog.conf is a copy of what `barf generate` prints for it; the WireGuard keys are in Vault at
# secret/machines/hv0-egg-irl/wireguard and seeded to /var/lib/wireguard at
# provision time.
{
  self,
  inputs,
  lib,
  pkgs,
  config,
  ...
}:

let
  inherit (inputs) disko;
in

{
  system.stateVersion = "26.05";

  imports = [
    disko.nixosModules.disko

    ./disko.nix
    ./network.nix
    ./consul.nix

    (self.lib.nixosModule "hardware/dell-r620")
    (self.lib.nixosModule "dns")
    (self.lib.nixosModule "gitops")
    (self.lib.nixosModule "vault-agent")
  ];

  gitops = {
    enable = true;
    ref = "main";
  };

  # Ported from the live dnsmasq config (no-resolv, server= lines, NetBox
  # records). The live box bound dnsmasq to vmbr1 only.
  dns.refresh.enable = true;
  services.dnsmasq.settings.interface = [ "vmbr1" ];

  vaultAgent.enable = true;
  # By address: this resolver does not answer the default name.
  vaultAgent.address = "https://10.3.2.24:8200";
  # Only rendered templates are needed here; don't expose the auto-auth token
  # via the localhost API proxy.
  vaultAgent.enableProxy = false;

  # node_exporter is scraped from inside the fabric (trustedInterfaces in
  # network.nix), not from the public interface.
  services.prometheus.exporters.node.openFirewall = lib.mkForce false;

  environment.systemPackages = [ pkgs.wireguard-tools ];

  networking = {
    # Public DNS for this box is hv0-egg-irl.catgirls.dev (A 209.251.245.111);
    # there is no generalprogramming.org record for it.
    domain = "catgirls.dev";
    useDHCP = false;
    hostId = "f66d6d49";
  };

  # BIOS-only box (R620 has no UEFI firmware). Root lives on the zroot ZFS
  # mirror; GRUB reads it directly, so both mirror disks get core.img in
  # their EF02 partitions.
  boot.loader.systemd-boot.enable = false;
  boot.loader.efi.canTouchEfiVariables = false;
  boot.loader.grub = {
    enable = true;
    efiSupport = false;
    zfsSupport = true;
    # devices is populated by disko from the EF02 partitions on the zroot
    # mirror disks (setting it here too duplicates each entry).
  };

  boot.supportedFilesystems = [ "zfs" ];
  boot.zfs.extraPools = [ "dpool" ];
  # The only filesystem on dpool is /data (marked noauto), which makes the
  # zfs module skip auto-importing dpool at boot. We still want the pool
  # imported so zfs-dpool-data.service can unlock/mount it after vault-agent.
  systemd.services.zfs-import-dpool.requiredBy = [ "zfs-import.target" ];
  # Root is unencrypted; don't let the initrd try to load dpool/data's key
  # before vault-agent can deliver it.
  boot.zfs.requestEncryptionCredentials = false;
  boot.kernelModules = [ "wireguard" ];
  swapDevices = [ ];

  # This host is a BGP/VPN router.
  boot.kernel.sysctl = {
    "net.ipv4.ip_forward" = 1;
    "net.ipv6.conf.all.forwarding" = 1;
  };

  # base.nix pins /etc/machine-id to a read-only store path + kernel
  # systemd.machine_id=, so the transient machine-id commit can never write.
  systemd.services.systemd-machine-id-commit.enable = lib.mkForce false;

  # disko generates a fileSystems."/data" entry for dpool/data; mark it
  # noauto so boot doesn't race the key delivery. zfs-dpool-data.service
  # mounts it explicitly after loading the key.
  fileSystems."/data" = lib.mkForce {
    device = "dpool/data";
    fsType = "zfs";
    options = [
      "noauto"
      "zfsutil"
    ];
  };

  # BIRD: vendored live configs. bird.conf is the barf-managed base that
  # includes /etc/bird/conf.d/*.conf; the drop-ins are the live ones.
  services.bird = {
    enable = true;
    package = pkgs.bird2;
    # The config includes drop-ins that only exist at runtime, so the
    # build-time check can't see them.
    checkConfig = false;
    config = builtins.readFile ./bird/bird.conf;
  };
  environment.etc."bird/conf.d/00-local.conf".source = ./bird/00-local.conf;
  environment.etc."bird/conf.d/genprog.conf".source = ./bird/genprog.conf;
  systemd.services.bird.reloadTriggers = [
    config.environment.etc."bird/conf.d/00-local.conf".source
    config.environment.etc."bird/conf.d/genprog.conf".source
  ];

  # WireGuard private keys live on disk root-only, seeded from Vault at
  # provision time: they are needed to bring up the fabric links, which is
  # the path Vault itself is reached over, so vault-agent cannot deliver
  # them at boot.
  systemd.tmpfiles.rules = [
    "d /var/lib/wireguard 0750 root systemd-network -"
  ];

  # systemd-networkd runs as systemd-network, not root: make the seeded keys
  # readable by it before networkd starts.
  systemd.services.wireguard-key-perms = {
    description = "Fix ownership/modes of WireGuard private keys for systemd-networkd";
    wantedBy = [ "systemd-networkd.service" ];
    before = [ "systemd-networkd.service" ];
    after = [ "local-fs.target" ];
    serviceConfig.Type = "oneshot";
    script = ''
      ${pkgs.coreutils}/bin/install -d -o root -g systemd-network -m 0750 /var/lib/wireguard
      for f in /var/lib/wireguard/*.key; do
        [ -e "$f" ] || continue
        ${pkgs.coreutils}/bin/chown root:systemd-network "$f"
        ${pkgs.coreutils}/bin/chmod 0640 "$f"
      done
    '';
  };

  # dpool/data is native-encrypted with keylocation
  # file:///run/vault-agent/dpool.key. Root does not need it at boot; once
  # vault-agent renders the key, load it and mount /data.
  vaultAgent.templates.dpool-key = {
    # Single line / no trailing newline so the bytes match what `just
    # provision` fed to disko at install time (a ZFS passphrase must match
    # exactly).
    contents = ''{{- with secret "secret/data/machines/hv0-egg-irl/zfs" }}{{ .Data.data.dpool_key }}{{- end }}'';
    destination = "/run/vault-agent/dpool.key";
    perms = "0600";
    command = "${pkgs.systemd}/bin/systemctl --no-block restart zfs-dpool-data.service";
  };

  systemd.services.zfs-dpool-data = {
    description = "Load dpool encryption key and mount /data";
    wantedBy = [ "multi-user.target" ];
    wants = [ "vault-agent-node.service" ];
    after = [
      "vault-agent-node.service"
      "zfs-import.target"
    ];
    # Rendered by vault-agent; skip quietly until it exists.
    unitConfig.ConditionPathExists = "/run/vault-agent/dpool.key";
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      if [ "$(${pkgs.zfs}/bin/zfs get -H -o value keystatus dpool/data)" = "unavailable" ]; then
        ${pkgs.zfs}/bin/zfs load-key dpool/data
      fi
      if ! ${pkgs.util-linux}/bin/mountpoint -q /data; then
        ${pkgs.zfs}/bin/zfs mount dpool/data
      fi
    '';
  };
}
