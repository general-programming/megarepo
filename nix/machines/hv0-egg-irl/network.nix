# hv0-egg-irl network: vmbr0 (public), vmbr1 (internal LAN), dum0 (underlay
# loopback), and the WireGuard mesh + unnumbered fabric links.
#
# Ported from the live Proxmox /etc/network/interfaces + /etc/network/
# interfaces.d. WireGuard private keys are NOT in the store: they are seeded
# from Vault (secret/machines/hv0-egg-irl/wireguard) into
# /var/lib/wireguard/<iface>.key at provision time.
{
  systemd.network = {
    enable = true;

    netdevs = {
      "10-vmbr0" = {
        netdevConfig = { Kind = "bridge"; Name = "vmbr0"; MACAddress = "90:b1:1c:34:28:f1"; };
      };
      "10-vmbr1" = {
        netdevConfig = { Kind = "bridge"; Name = "vmbr1"; MACAddress = "f6:19:a3:41:b4:7c"; };
      };
      "10-dum0" = {
        netdevConfig = { Kind = "dummy"; Name = "dum0"; };
      };
      "wg1" = {
        netdevConfig = {
          Kind = "wireguard";
          Name = "wg1";
          MTUBytes = 1420;
        };
        wireguardConfig = {
          PrivateKeyFile = "/var/lib/wireguard/wg1.key";
          ListenPort = 50421;
        };
        wireguardPeers = [
          {
            PublicKey = "JV4cX1rMqXiBNVZcaPc/Day9RWd/E9gzbqVFP6omHQ8=";
            AllowedIPs = [ "172.19.69.69/32" ];
          }
          {
            PublicKey = "a5aQijcmxRrFVk0gSfn1KNoiUC0HNWSQs7Kczz38NQU=";
            AllowedIPs = [ "172.19.69.2/32" ];
          }
          {
            PublicKey = "+pZ+mOECtkpto4KsZObLaJr85ZcZac2uRtbbyJI5YQg=";
            AllowedIPs = [ "172.19.69.3/32" ];
          }
          {
            PublicKey = "pk43rGMNDBJhPzbnk2y6Sk1HzvEcgx4Is4oxXp+4LlE=";
            AllowedIPs = [ "172.19.69.7/32" ];
          }
          {
            PublicKey = "5reLL+5BYZvo0xLzUeunbXDZrCIYoCZsufWY/R6pomA=";
            AllowedIPs = [ "172.19.69.8/32" ];
          }
          {
            PublicKey = "TktBEcs9pzvVeqJYXqgt7fHlmiGaR4WYi3sDhZcBq0U=";
            AllowedIPs = [ "172.19.69.4/32" ];
          }
          {
            PublicKey = "dPVTJanLDyXkchyc5ZRizK4Yg6dByKb21PebZkmA2UE=";
            AllowedIPs = [ "172.19.69.9/32" "0.0.0.0/0" ];
          }
          {
            PublicKey = "XdZm8+Q8gxBZ8nYm+SQe6dI70jnNPQp2EM3UR+dE9Vc=";
            AllowedIPs = [ "172.16.69.11/32" ];
            Endpoint = "73.109.228.217:42069";
          }
          {
            PublicKey = "arR3m4yT+ek2KHIQqmfSJ5RRI0aL2AIAqEmUeYP8qQo=";
            AllowedIPs = [ "172.19.69.72/32" ];
          }
          {
            PublicKey = "dMmC48xh9y5B48o6yPiKHnywOU2OGx+o2ij1yzcF4lE=";
            AllowedIPs = [ "172.19.69.99/32" ];
          }
          {
            PublicKey = "1e6hdJJq0wMDHdRxA1lLUHSXdcGm7uOS2ze2KJ9uzkA=";
            AllowedIPs = [ "172.19.69.70/32" ];
          }
          {
            PublicKey = "/2q7iiqFY0gC4n+l/vxeu1VLWHh6GcWOsgWZg3UJZnY=";
            AllowedIPs = [ "172.19.69.10/32" "192.168.88.0/24" ];
            Endpoint = "82.0.224.2:27660";
          }
          {
            PublicKey = "OH1lX4djNA3y55ndeiC3XNjbQWEZ1AoUIZWwtsR9jDk=";
            AllowedIPs = [ "172.19.69.11/32" "192.168.40.0/24" ];
          }
          {
            PublicKey = "XD9rhs24PLi1Uop4GrJE55fC2W1iUBO/2Bo+QID6LHM=";
            AllowedIPs = [ "172.19.69.71/32" ];
          }
          {
            PublicKey = "510jLSImiPViyDHaD1KwTJo5HvzmLEjEBFracE0swws=";
            AllowedIPs = [ "172.19.69.79/32" ];
          }
          {
            PublicKey = "Pukw1cgM9gbpZojCEWqPKf030YsBF62iWYEtM7uoimc=";
            AllowedIPs = [ "172.19.69.80/32" ];
          }
          {
            PublicKey = "8tQkhTaAcwDANuY4fW1LwrfcFcRel4Bt5zPDRS7F5QM=";
            AllowedIPs = [ "172.19.69.216/32" ];
          }
          {
            PublicKey = "2I5cs2SMM7ewcWkE5SzY7VWqrVDycb5aaN0pzaVThUc=";
            AllowedIPs = [ "172.19.69.169/32" ];
          }
          {
            PublicKey = "nsHDHCZeRG6ytLbZqgL63GsHihCP+mM/IWxTBiWnQyE=";
            AllowedIPs = [ "172.19.69.112/32" ];
          }
          {
            PublicKey = "lbnZa3WNygaCk9sJ8FxKlLLqMTsNSfAGv09LKcZtRgE=";
            AllowedIPs = [ "172.19.69.170/32" ];
            Endpoint = "217.131.2.29:52738";
          }
        ];
      };
      "wg2" = {
        netdevConfig = {
          Kind = "wireguard";
          Name = "wg2";
          MTUBytes = 1420;
        };
        wireguardConfig = {
          PrivateKeyFile = "/var/lib/wireguard/wg2.key";
          ListenPort = 52421;
        };
        wireguardPeers = [
          {
            PublicKey = "lbnZa3WNygaCk9sJ8FxKlLLqMTsNSfAGv09LKcZtRgE=";
            AllowedIPs = [ "172.19.79.170/32" ];
          }
          {
            PublicKey = "4yZwwViu+cGGmrMJ9+hs8YWlzh/Xjy7l/kTGuEIwQUk=";
            AllowedIPs = [ "172.19.79.111/32" ];
          }
        ];
      };
      "wg51399" = {
        netdevConfig = {
          Kind = "wireguard";
          Name = "wg51399";
          MTUBytes = 1420;
        };
        wireguardConfig = {
          PrivateKeyFile = "/var/lib/wireguard/wg51399.key";
          ListenPort = 51399;
        };
        wireguardPeers = [
          {
            PublicKey = "nXGGpsI9oPymO21sKYjWGQt/IFGzfBRryD1r9OcveEw=";
            AllowedIPs = [ "0.0.0.0/0" "::/0" ];
        Endpoint = "[2602:fa6d:10:ffff::f02]:51399";
            PersistentKeepalive = 10;
          }
        ];
      };
      "wg51401" = {
        netdevConfig = {
          Kind = "wireguard";
          Name = "wg51401";
          MTUBytes = 1420;
        };
        wireguardConfig = {
          PrivateKeyFile = "/var/lib/wireguard/wg51401.key";
          ListenPort = 51401;
        };
        wireguardPeers = [
          {
            PublicKey = "ieer2gS4rsTRHvQAj72QqX8tDLeDUpZu1jLQS+/zEyI=";
            AllowedIPs = [ "0.0.0.0/0" "::/0" ];
        Endpoint = "[2602:fa6d:10:ffff::f13]:51401";
            PersistentKeepalive = 10;
          }
        ];
      };
    };

    networks = {
      "10-eno1" = {
        matchConfig.Name = "eno1";
        networkConfig.Bridge = "vmbr0";
        linkConfig.RequiredForOnline = "carrier";
      };
      "10-vmbr0" = {
        matchConfig.Name = "vmbr0";
        address = [ "209.251.245.111/24" ];
        routes = [
          { Gateway = "209.251.245.254"; }
          # Fallback for the advertised default route (metric 1024), which can
          # take minutes to return after networkd restarts. The tunnels to sea1
          # run over IPv6, so without it the fabric and OpenBao are gone.
          { Gateway = "fe80::1"; Metric = 2048; }
          { Destination = "10.0.0.0/8"; Type = "blackhole"; Metric = 200; }
          { Destination = "172.16.0.0/12"; Type = "blackhole"; Metric = 200; }
          { Destination = "192.168.0.0/16"; Type = "blackhole"; Metric = 200; }
        ];
        networkConfig = {
          IPv6AcceptRA = true;
          IPv6PrivacyExtensions = "no";
        };
        linkConfig.RequiredForOnline = "routable";
      };
      "10-vmbr1" = {
        matchConfig.Name = "vmbr1";
        address = [ "192.168.3.1/24" ];
        networkConfig.ConfigureWithoutCarrier = true;
        linkConfig.RequiredForOnline = false;
      };
      "10-dum0" = {
        matchConfig.Name = "dum0";
        address = [ "2602:fa6d:f:aaaa::f06/128" ];
        networkConfig.ConfigureWithoutCarrier = true;
        linkConfig.RequiredForOnline = false;
      };
      "20-wg1" = {
        matchConfig.Name = "wg1";
        address = [ "172.19.69.1/24" ];
        routes = [
          { Destination = "192.168.88.0/24"; PreferredSource = "192.168.3.1"; }
          { Destination = "192.168.40.0/24"; PreferredSource = "192.168.3.1"; }
        ];
        networkConfig = { ConfigureWithoutCarrier = true; IPv6AcceptRA = false; };
        linkConfig.RequiredForOnline = false;
      };
      "20-wg2" = {
        matchConfig.Name = "wg2";
        address = [ "172.19.79.1/24" ];
        networkConfig = { ConfigureWithoutCarrier = true; IPv6AcceptRA = false; };
        linkConfig.RequiredForOnline = false;
      };
      "20-wg51399" = {
        matchConfig.Name = "wg51399";
        address = [ "fe80::6/64" ];
        networkConfig = { ConfigureWithoutCarrier = true; IPv6AcceptRA = false; };
        linkConfig.RequiredForOnline = false;
      };
      "20-wg51401" = {
        matchConfig.Name = "wg51401";
        address = [ "fe80::6/64" ];
        networkConfig = { ConfigureWithoutCarrier = true; IPv6AcceptRA = false; };
        linkConfig.RequiredForOnline = false;
      };
    };
  };

  # The public interface only needs WireGuard + SSH (opened by base.nix);
  # everything on the internal/fabric links is trusted.
  networking.nftables.enable = true;

  networking.firewall = {
    # Match the live host's FORWARD policy (drop) + explicit accepts below.
    filterForward = true;
    trustedInterfaces = [
      "vmbr1"
      "wg1"
      "wg2"
      "wg51399"
      "wg51401"
      "dum0"
    ];
    allowedUDPPorts = [
      50421
      52421
      51399
      51401
    ];
    # Ported from the live `table ip filter` FORWARD chain: this host routes
    # between vmbr1 / the WireGuard mesh and the public interface.
    extraForwardRules = ''
      iifname "vmbr1" accept
      oifname "vmbr1" accept
      iifname "wg*" accept
      oifname "wg*" accept
    '';
  };

  # Ported from the live host's `table ip nat`:
  #   - masquerade router/VPN traffic out vmbr0
  #   - public-IP DNAT port forwards (10.3.0.11 is the sea1 game server;
  #     192.168.3.x targets are the old vmbr1 LAN — kept verbatim).
  networking.nftables.tables.hv0-nat = {
    family = "ip";
    content = ''
      chain prerouting {
        type nat hook prerouting priority dstnat; policy accept;
        ip daddr 209.251.245.111 tcp dport 7621 dnat to 192.168.3.4
        ip daddr 209.251.245.111 tcp dport 7777 dnat to 192.168.3.4
        ip daddr 209.251.245.111 udp dport 7778 dnat to 10.3.0.11
        ip daddr 209.251.245.111 tcp dport 22222 dnat to 192.168.3.126:22
        ip daddr 209.251.245.111 udp dport 24454 dnat to 10.3.0.11
        ip daddr 209.251.245.111 udp dport 24455 dnat to 192.168.3.126
        ip daddr 209.251.245.111 tcp dport 25565 dnat to 10.3.0.11
        ip daddr 209.251.245.111 tcp dport 25566 dnat to 192.168.3.4
        ip daddr 209.251.245.111 tcp dport 25567 dnat to 192.168.3.4
        ip daddr 209.251.245.111 meta l4proto { tcp, udp } th dport 25568 dnat to 192.168.3.142:25565
        ip daddr 209.251.245.111 meta l4proto { tcp, udp } th dport 25569 dnat to 192.168.3.142
        ip daddr 209.251.245.111 tcp dport 25570 dnat to 10.3.0.11:25566
        ip daddr 209.251.245.111 tcp dport 25580 dnat to 10.3.0.11
        ip daddr 209.251.245.111 tcp dport 25583 dnat to 10.3.0.11
        ip daddr 209.251.245.111 tcp dport 25592 dnat to 10.3.0.11
        ip daddr 209.251.245.111 meta l4proto { tcp, udp } th dport 25589 dnat to 192.168.3.126:25565
        ip daddr 209.251.245.111 meta l4proto { tcp, udp } th dport 26565 dnat to 10.3.0.11
        ip daddr 209.251.245.111 udp dport 27015 dnat to 10.3.0.11
        ip daddr 209.251.245.111 udp dport 27016 dnat to 10.3.0.11
        ip daddr 209.251.245.111 tcp dport 30239 dnat to 192.168.3.5
        ip daddr 209.251.245.111 tcp dport 30240 dnat to 192.168.3.5
        ip daddr 209.251.245.111 tcp dport 30300-30350 dnat to 192.168.3.5
        ip daddr 209.251.245.111 udp dport 34197 dnat to 10.3.0.11
      }
      chain postrouting {
        type nat hook postrouting priority srcnat; policy accept;
        iifname "vmbr1" oifname "vmbr0" masquerade
        iifname "wg*" oifname "vmbr0" masquerade
      }
    '';
  };
}
