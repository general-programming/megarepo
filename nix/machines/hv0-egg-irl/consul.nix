# Standalone single-node Consul server in dc1, matching the pre-reimage
# host. (A client joining sea420-core at 10.3.0.3 was tried first, but
# sea420-core's consul is currently down — 8300/8301/8500 all refuse.)
# Revisit joining the sea1 dc once sea420-core's consul is healthy again.
{ lib, ... }:
{
  services.consul = {
    enable = true;
    extraConfig = {
      server = true;
      bootstrap_expect = 1;
      ui = false;
      enable_local_script_checks = true;
      datacenter = "dc1";
      bind_addr = "192.168.3.1";
      alt_domain = "consul.generalprogramming.org";

      services = [
        {
          name = "node_exporter";
          id = "node_exporter";
          port = 9100;
          tags = [
            "node_exporter"
            "prometheus"
          ];
          checks = [
            {
              name = "node_exporter on port 9100";
              interval = "10s";
              http = "http://localhost:9100";
              timeout = "5s";
            }
          ];
        }
      ];
    };
  };

  # Wait for the internal address to exist before binding.
  systemd.services.consul = {
    wants = [ "network-online.target" ];
    after = [ "network-online.target" ];
  };
}
