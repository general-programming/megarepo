{
  self,
  inputs,
  config,
  ...
}:

let
  inherit (inputs)
    disko
    ;
in

{
  system.stateVersion = "26.05";

  imports = [
    disko.nixosModules.disko

    (self.lib.nixosModule "disk/zfs-mirror")
    (self.lib.nixosModule "hardware/proxmox-vm")
    (self.lib.nixosModule "dns")
    (self.lib.nixosModule "kea")
    (self.lib.nixosModule "gitops")
    (self.lib.nixosModule "glances-tty")
    (self.lib.nixosModule "impermanence")
    (self.lib.nixosModule "salt-master")
    (self.lib.nixosModule "vault-agent")
    (self.lib.nixosModule "site_fmt2_hacks")
    # (self.lib.nixosModule "network")
    # (self.lib.nixosModule "ssh")
    # (self.lib.nixosModule "secureboot")

    ./consul.nix
  ];

  # Hourly DNS/DHCP regeneration from NetBox, keyed via vault-agent.
  dns.refresh.enable = true;
  # No Vault node in fmt2 any more; the name is sea1's voter.
  dns.refresh.localAddresses = [ "/vault-proxy.catgirls.dev/10.3.2.24" ];

  # DHCP for the fmt2 subnets via Kea, verbatim parity with the retired
  # isc-dhcpd on fmt2-core-0/oob-backup (pools, options, lease times, PXE
  # chain via 10.65.67.2). DNS handed out is this host (10.65.67.5).
  # No DHCPv6: the legacy v6 config was never real.
  kea = {
    enable = true;
    interfaces = [ "eno1" "vlan5" "vlan1000" ];
    dhcp4 = {
      optionData = [
        { name = "domain-name"; data = "lasagna.dev"; }
      ];
      # isc-dhcpd's class "pxeclients": iPXE chains to the boot worker,
      # plain PXE gets arch-matched iPXE binaries via TFTP. For
      # boot-file-name the first matching class wins, so ipxe sits first.
      clientClasses = [
        {
          name = "ipxe";
          test = "option[77].text == 'iPXE'";
          boot-file-name = "http://bootstraper.butt.workers.dev/config/boot";
        }
        {
          name = "pxe-bios";
          test = "not member('ipxe') and substring(option[60].text,0,9) == 'PXEClient' and option[93].hex == 0x0000";
          boot-file-name = "ipxe.kpxe";
        }
        {
          name = "pxe-efi";
          test = "not member('ipxe') and substring(option[60].text,0,9) == 'PXEClient' and (option[93].hex == 0x0007 or option[93].hex == 0x0009)";
          boot-file-name = "ipxe.efi";
        }
      ];
      subnets = [
        {
          id = 1;
          subnet = "79.110.170.0/24";
          pools = [ { pool = "79.110.170.240 - 79.110.170.254"; } ];
          option-data = [
            { name = "routers"; data = "79.110.170.1"; }
            { name = "domain-name-servers"; data = "1.1.1.1, 95.217.25.217, 8.8.8.8"; }
          ];
          valid-lifetime = 86400;
          max-valid-lifetime = 604800;
        }
        {
          id = 2;
          subnet = "10.65.67.0/24";
          pools = [ { pool = "10.65.67.128 - 10.65.67.254"; } ];
          next-server = "10.65.67.2";
          option-data = [
            { name = "routers"; data = "10.65.67.1"; }
            { name = "domain-name-servers"; data = "10.65.67.5, 1.1.1.1"; }
            { name = "tftp-server-name"; data = "10.65.67.2"; }
          ];
          valid-lifetime = 604800;
          max-valid-lifetime = 10368000;
        }
        {
          id = 3;
          subnet = "10.255.1.0/24";
          pools = [ { pool = "10.255.1.128 - 10.255.1.254"; } ];
          option-data = [
            { name = "routers"; data = "10.255.1.1"; }
            { name = "domain-name-servers"; data = "10.255.1.9, 10.255.1.1"; }
          ];
          valid-lifetime = 604800;
          max-valid-lifetime = 10368000;
        }
      ];
    };
  };

  # Second salt master (multi-master with the sea1 box); states via gitfs,
  # secrets via vault-agent. See docs/salt/secrets.md.
  saltMaster.enable = true;

  vaultAgent = {
    enable = true;

    # Example secret rendered to tmpfs; consume with EnvironmentFile= or
    # LoadCredential= from a systemd service.
    # templates.example = {
    #   contents = ''
    #     {{- with secret "kv/data/fmt2-core/example" }}
    #     EXAMPLE_TOKEN={{ .Data.data.token }}
    #     {{- end }}
    #   '';
    #   destination = "/run/secrets/example.env";
    # };
  };

  gitops = {
    enable = true;
    ref = "main";
  };

  networking = {
    hostName = "fmt2-core";
    domain = "generalprogramming.org";
    hostId = "31ad426c";
  };

  boot.loader.systemd-boot = {
    enable = false;
  };

  boot.loader.grub = {
    enable = true;
    efiSupport = true;
    # Both ESPs are 512 MiB; old kernels have blocked unattended switches.
    configurationLimit = 3;

    mirroredBoots = [
      { path = "/boot"; devices = [ "nodev" ]; }
      { path = "/boot1"; devices = [ "nodev" ]; }
    ];
  };

  # dnsmasq
  services.dnsmasq = {
    settings.interface = [
      "vlan5"
      "vlan1000"
    ];
  };

  # Networking
  networking.useDHCP = false;

  # Primary is eno1, uses DHCP
  systemd.network.enable = true;

  systemd.network = {
    netdevs = {
      "20-vlan5" = {
        netdevConfig = {
          Kind = "vlan";
          Name = "vlan5";
        };
        vlanConfig.Id = 5;
      };

      "20-vlan1000" = {
        netdevConfig = {
          Kind = "vlan";
          Name = "vlan1000";
        };
        vlanConfig.Id = 1000;
      };
    };

    networks = {
      # Primary is eno1, with dhcpv4, separate vrf, no dhcpv6
      "10-primary" = {
        matchConfig.Name = "eno1";
        address = [
          "79.110.170.3/24"
        ];

        routes = [
          { Gateway = "79.110.170.1"; }
        ];

        vlan = [
          "vlan5"
          "vlan1000"
        ];

        linkConfig.RequiredForOnline = "routable";
      };


      # Secondary is eno2, no dhcpv4, separate vrf, with dhcpv6
      "10-secondary" = {
         matchConfig.Name = "eno2";
        networkConfig = {
          DHCP = "ipv6";
        };
      };

      # VLANs
      "20-vlan5" = {
        matchConfig.Name = "vlan5";
        address = [
          "10.65.67.5/24"
        ];

        routes = [
          {
            Destination = "10.0.0.0/8";
            Gateway = "10.65.67.1";
          }
        ];
      };

      "20-vlan1000" = {
        matchConfig.Name = "vlan1000";
        address = [
          "10.255.1.9/24"
        ];
      };
    };
  };
}
