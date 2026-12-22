# Oracle Cloud A1 instance in Ashburn. Runbook: docs/nix/oci-app-arm64-1.md.
{
  lib,
  modulesPath,
  self,
  inputs,
  ...
}:

{
  system.stateVersion = "26.05";

  imports = [
    (modulesPath + "/profiles/qemu-guest.nix")
    inputs.disko.nixosModules.disko
    (self.lib.nixosModule "gitops")
    ./disko.nix
    ./seal-vault.nix
    ./metrics.nix
  ];

  nixpkgs.hostPlatform = "aarch64-linux";
  hardware.cpu.intel.updateMicrocode = lib.mkForce false;
  hardware.cpu.amd.updateMicrocode = lib.mkForce false;

  gitops.enable = true;

  # Boot through EFI/BOOT/BOOTAA64.EFI; OCI may not keep NVRAM entries.
  boot.loader.efi.canTouchEfiVariables = false;
  boot.loader.systemd-boot.configurationLimit = 10;
  # The OCI serial console, the only way in without a network.
  boot.kernelParams = [ "console=ttyAMA0,115200" ];

  # nofail: without its data the box must still boot far enough for ssh.
  fileSystems."/data" = {
    device = "/dev/disk/by-label/oci-data";
    fsType = "ext4";
    options = [
      "noatime"
      "nofail"
    ];
  };

  networking = {
    domain = "generalprogramming.org";
    useDHCP = false;
    nftables.enable = true;
    firewall = {
      trustedInterfaces = [ "tailscale0" ];
      extraInputRules = ''
        ip saddr 10.0.0.0/8 tcp dport { 8200, 8428, 9100 } accept
      '';
    };
  };
  # Our machine-id is a store file, so this always fails, and comin counts a
  # failed unit as a failed deploy.
  systemd.services.systemd-machine-id-commit.enable = false;

  services.prometheus.exporters.node.openFirewall = lib.mkForce false;

  systemd.network.enable = true;
  systemd.network.networks."10-primary" = {
    matchConfig.MACAddress = "02:00:17:0f:d8:5a";
    networkConfig.DHCP = "ipv4";
    dhcpV4Config.UseMTU = true;
    linkConfig.RequiredForOnline = "routable";
  };

  # The node identity lives on the data volume: the Vault voters reach their
  # unseal provider by this tailnet address.
  services.tailscale.enable = true;
  fileSystems."/var/lib/tailscale" = {
    device = "/data/tailscale";
    fsType = "none";
    options = [
      "bind"
      "nofail"
    ];
    depends = [ "/data" ];
  };
  systemd.services.tailscaled = {
    unitConfig.RequiresMountsFor = [ "/var/lib/tailscale" ];
  };
}
