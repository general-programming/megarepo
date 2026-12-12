# Vault raft voter for sea1 (KubeVirt guest). Runbook: docs/nix/vault-server.md.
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
    address = "10.3.2.24";
    # The fmt2 nodes are here for the join only; drop them with their certs.
    peers = [
      "10.3.0.24"
      "10.65.67.24"
      "10.65.67.25"
      "10.65.67.26"
    ];
  };

  networking = {
    hostName = "sea1-vault-0";
    domain = "generalprogramming.org";
    hostId = "ef391062";
    useDHCP = false;
    nameservers = [ "10.3.2.6" ];
  };

  # Static, and matched by MAC: the address is a cert SAN and the NIC name
  # differs between hypervisors.
  systemd.network.enable = true;
  systemd.network.networks."10-primary" = {
    matchConfig.MACAddress = "02:76:61:75:6c:01";
    address = [ "10.3.2.24/23" ];
    routes = [ { Gateway = "10.3.2.1"; } ];
    linkConfig.RequiredForOnline = "routable";
  };
}
