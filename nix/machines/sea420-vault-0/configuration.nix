# Vault raft voter for sea420 (Proxmox guest on sea420-hv-2). Runbook: docs/nix/vault-server.md.
{
  self,
  inputs,
  ...
}:

{
  system.stateVersion = "26.05";

  imports = [
    inputs.disko.nixosModules.disko

    (self.lib.nixosModule "disk/zfs-single")
    (self.lib.nixosModule "hardware/proxmox-vm")
    (self.lib.nixosModule "gitops")
    (self.lib.nixosModule "vault-server")
  ];

  # Activations never restart Vault (services.vault sets restartIfChanged =
  # false), so tracking main is safe; restarts are deliberate, one node at a time.
  gitops.enable = true;

  vaultServer = {
    enable = true;
    address = "10.3.0.24";
    # The fmt2 nodes are here for the join only; drop them with their certs.
    peers = [
      "10.3.2.24"
      "10.65.67.24"
      "10.65.67.25"
      "10.65.67.26"
    ];
  };

  networking = {
    hostName = "sea420-vault-0";
    domain = "generalprogramming.org";
    hostId = "08e5736b";
    useDHCP = false;
    nameservers = [ "10.3.0.3" ];
  };

  # Static, and matched by MAC: the address is a cert SAN and the NIC name
  # differs between hypervisors.
  systemd.network.enable = true;
  systemd.network.networks."10-primary" = {
    matchConfig.MACAddress = "02:76:61:75:6c:02";
    address = [ "10.3.0.24/23" ];
    routes = [ { Gateway = "10.3.0.1"; } ];
    linkConfig.RequiredForOnline = "routable";
  };
}
