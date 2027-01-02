# OpenBao server: one raft voter with a self-renewing listener certificate.
#
# The storage was taken over in place from HashiCorp Vault 2.2.2 on 2026-12-29.
# The old server stays installed as `vault.service`, stopped, with its data
# untouched in /var/lib/vault: that is the way back.
#
# TLS is pinned by default: each node serves a self-signed certificate from
# ./certs, and every node trusts exactly the certificates in that directory.
# `pki.enable` swaps that for a vault-agent-renewed cert from pki_internal.
# Runbook: docs/nix/vault-server.md.

{
  lib,
  pkgs,
  config,
  inputs,
  ...
}:

let
  cfg = config.vaultServer;
  baoPkgs = inputs.nixpkgs-openbao.legacyPackages.${pkgs.stdenv.hostPlatform.system};
  baoDir = "/var/lib/openbao";
  baoTlsDir = "${baoDir}/tls";
  baoBundle = "${baoTlsDir}/bundle.pem";
  baoCert = if cfg.pki.enable then baoBundle else "${./certs + "/${config.networking.hostName}.crt"}";
  baoKey = if cfg.pki.enable then baoBundle else "${baoTlsDir}/key.pem";
  fqdn = "${config.networking.hostName}.${config.networking.domain}";
  rootCa = ../../../common/root_ca.crt;
  tlsDir = "/var/lib/vault/tls";
  bundle = "${tlsDir}/bundle.pem";
  certFiles = lib.filterAttrs (name: _: lib.hasSuffix ".crt" name) (builtins.readDir ./certs);
  pinned = pkgs.concatText "vault-pinned.pem" (map (name: ./certs + "/${name}") (lib.attrNames certFiles));
  trust = if cfg.pki.enable then rootCa else pinned;
in
{
  imports = [
    ../vault-agent.nix
    ./snapshot.nix
  ];

  options.vaultServer = {
    enable = lib.mkEnableOption "OpenBao server (raft voter)";

    address = lib.mkOption {
      type = lib.types.str;
      example = "10.3.2.24";
      description = "This node's LAN address: api_addr, cluster_addr and a cert IP SAN.";
    };

    peers = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      example = [ "10.3.0.24" ];
      description = "Addresses of the other voters; each becomes a retry_join target.";
    };

    frontNames = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ "vault-proxy.catgirls.dev" ];
      description = "Client-facing names every node answers for, added as DNS SANs.";
    };

    pki = {
      enable = lib.mkEnableOption "a vault-agent-renewed listener certificate instead of the pinned one";

      path = lib.mkOption {
        type = lib.types.str;
        default = "pki_internal/issue/vault-server";
        description = "PKI issue path for the listener certificate.";
      };

      ttl = lib.mkOption {
        type = lib.types.str;
        default = "2160h";
        description = "Requested certificate lifetime; renewed at two thirds of it.";
      };
    };

    inletPort = lib.mkOption {
      type = lib.types.port;
      default = 8443;
      description = "Listener for clients outside the LAN and tailnet; refuses a TLS handshake without a ./client-ca.crt certificate.";
    };

    sealSettingsPath = lib.mkOption {
      type = lib.types.str;
      default = "${baoDir}/seal.hcl";
      description = "Seeded file holding the seal stanza and its token; never in the Nix store.";
    };

    breakGlassPort = lib.mkOption {
      type = lib.types.port;
      default = 8210;
      description = "Loopback listener that accepts `bao operator generate-root` without a token. The other listeners refuse it.";
    };

    tailscaleAuthKeyFile = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/tailscale-authkey";
      description = "Seeded tailnet pre-auth key; only read while the node is logged out.";
    };

    certRequest = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      readOnly = true;
      description = "Names and addresses the certificate carries, shared with the justfile recipes.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = !(config.gpTailscale.enable or false);
        message = "vaultServer: gpTailscale gets its key from Vault, which needs the tailnet to unseal.";
      }
    ];

    vaultServer.certRequest = {
      common_name = fqdn;
      alt_names = lib.concatStringsSep "," cfg.frontNames;
      ip_sans = "${cfg.address},127.0.0.1";
    };

    services.openbao = {
      enable = true;
      package = baoPkgs.openbao;
      plugins = [ (baoPkgs.openbaoPlugins.callPackage ../../pkgs/openbao-auth-ldap.nix { }) ];

      settings = {
        ui = true;
        api_addr = "https://${cfg.address}:8200";
        cluster_addr = "https://${cfg.address}:8201";

        listener.default = {
          type = "tcp";
          address = "0.0.0.0:8200";
          cluster_address = "0.0.0.0:8201";
          tls_cert_file = baoCert;
          tls_key_file = baoKey;
          tls_min_version = "tls12";
        };

        # The only listener the edge forwards to. mTLS gates the transport;
        # OpenBao auth still applies on top.
        listener.inlet = {
          type = "tcp";
          address = "0.0.0.0:${toString cfg.inletPort}";
          cluster_address = "127.0.0.1:${toString (cfg.inletPort + 1)}";
          tls_cert_file = baoCert;
          tls_key_file = baoKey;
          tls_min_version = "tls12";
          tls_require_and_verify_client_cert = true;
          tls_client_ca_file = "${./client-ca.crt}";
        };

        # Way in when every human login is down: root on the node plus three
        # recovery shares.
        listener.breakglass = {
          type = "tcp";
          address = "127.0.0.1:${toString cfg.breakGlassPort}";
          cluster_address = "127.0.0.1:${toString (cfg.breakGlassPort + 1)}";
          tls_cert_file = baoCert;
          tls_key_file = baoKey;
          disable_unauthed_generate_root_endpoints = false;
        };

        storage.raft = {
          path = "${baoDir}/data";
          node_id = config.networking.hostName;
        }
        # An empty list is a config error.
        // lib.optionalAttrs (cfg.peers != [ ]) {
          retry_join = map (peer: {
            leader_api_addr = "https://${peer}:8200";
            leader_ca_cert_file = "${trust}";
          }) cfg.peers;
        };
      };

      extraArgs = [
        "-config"
        cfg.sealSettingsPath
      ];
    };

    # A fixed user, so the seeded files and the pki bundle have an owner.
    users.users.openbao = {
      isSystemUser = true;
      group = "openbao";
    };
    users.groups.openbao = { };

    systemd.services.openbao = {
      wants = [ "network-online.target" ];
      after = [
        "network-online.target"
        "tailscaled.service"
      ];
      # Without storage it would sit uninitialized on the clients' address.
      unitConfig.ConditionPathExists = "${baoDir}/data";
      # Keep retrying while the tailnet comes up instead of failing for good.
      startLimitIntervalSec = lib.mkForce 0;
      serviceConfig = {
        DynamicUser = lib.mkForce false;
        RestartSec = "5s";
        TimeoutStartSec = "infinity";
        # Seeded files arrive owned by root.
        ExecStartPre = [
          "+${pkgs.coreutils}/bin/chown -R openbao:openbao ${baoDir}"
        ];
      };
    };

    # HashiCorp Vault, kept only as the way back. See docs/nix/vault-server.md.
    systemd.services.vault.wantedBy = lib.mkForce [ ];
    services.vault = {
      enable = true;
      # Unfree, so Hydra has no build of pkgs.vault; -bin is a plain fetchurl.
      package = pkgs.vault-bin;

      address = "0.0.0.0:8200";
      # pki: one file for both, since a second template would be a second
      # issue call, i.e. a certificate and a key that do not match.
      tlsCertFile =
        if cfg.pki.enable then bundle else "${./certs + "/${config.networking.hostName}.crt"}";
      tlsKeyFile = if cfg.pki.enable then bundle else "${tlsDir}/key.pem";

      storageBackend = "raft";
      storagePath = "/var/lib/vault";

      listenerExtraConfig = ''
        tls_min_version = "tls12"
        cluster_address = "0.0.0.0:8201"
      '';

      storageConfig = ''
        node_id = "${config.networking.hostName}"
      ''
      + lib.concatMapStrings (peer: ''
        retry_join {
          leader_api_addr     = "https://${peer}:8200"
          leader_ca_cert_file = "${trust}"
        }
      '') cfg.peers;

      extraConfig = ''
        api_addr     = "https://${cfg.address}:8200"
        cluster_addr = "https://${cfg.address}:8201"
        disable_mlock = true
        ui = true

        # The only listener the edge forwards to. mTLS gates the transport;
        # Vault auth still applies on top.
        listener "tcp" {
          address         = "0.0.0.0:${toString cfg.inletPort}"
          cluster_address = "127.0.0.1:${toString (cfg.inletPort + 1)}"
          tls_cert_file   = "${config.services.vault.tlsCertFile}"
          tls_key_file    = "${config.services.vault.tlsKeyFile}"
          tls_min_version = "tls12"
          tls_require_and_verify_client_cert = true
          tls_client_ca_file = "${./client-ca.crt}"
        }
      '';

      extraSettingsPaths = [ "/var/lib/vault/seal.hcl" ];
    };

    # Loopback, unverified on purpose: an expired cert must not be able to
    # stop the agent that replaces it. A standby forwards the issue call.
    vaultAgent = lib.mkIf cfg.pki.enable {
      enable = true;
      address = "https://127.0.0.1:8200";
      tlsSkipVerify = true;
      templates.vault-tls = {
        destination = baoBundle;
        perms = "0640";
        # The agent is root and `perms` cannot set a group. Reload only: a
        # restart would interrupt the cluster.
        command = "${pkgs.coreutils}/bin/chgrp openbao ${baoBundle}; ${pkgs.systemd}/bin/systemctl reload openbao.service || true";
        # pkiCert, not secret: secret re-issues on every agent restart.
        contents = ''
          {{- with pkiCert "${cfg.pki.path}" ${
            lib.concatStringsSep " " (
              lib.mapAttrsToList (k: v: ''"${k}=${v}"'') (cfg.certRequest // { inherit (cfg.pki) ttl; })
            )
          } -}}
          {{ .Cert }}
          {{ .CA }}
          {{ .Key }}
          {{- end }}
        '';
      };
    };
    # mkIf on the whole set: defining any leaf would create the instance.
    services.vault-agent.instances = lib.mkIf cfg.pki.enable {
      node.settings.template_config.lease_renewal_threshold = 0.66;
    };

    systemd.tmpfiles.rules = [
      "d ${tlsDir} 0750 vault vault"
      "d ${baoDir} 0700 openbao openbao"
      "d ${baoTlsDir} 0750 openbao openbao"
    ];

    # The seal provider is only reachable over the tailnet.
    services.tailscale = {
      enable = true;
      authKeyFile = cfg.tailscaleAuthKeyFile;
    };

    systemd.services.vault = {
      wants = [ "network-online.target" ];
      after = [
        "network-online.target"
        "tailscaled.service"
      ];
      # Keep retrying while the tailnet comes up instead of failing for good.
      startLimitIntervalSec = lib.mkForce 0;
      serviceConfig.RestartSec = "5s";
      # nixos-anywhere plants seeded files as root. tmpfiles cannot fix that:
      # it refuses a root-owned file under a vault-owned directory.
      serviceConfig.ExecStartPre = [
        "+${pkgs.coreutils}/bin/chown -R vault:vault ${tlsDir} /var/lib/vault/seal.hcl"
      ];
    };

    # The machine-id is a store file, so this always fails, and comin counts a
    # failed unit as a failed deploy.
    systemd.services.systemd-machine-id-commit.enable = false;

    security.pki.certificateFiles = [ trust ];

    networking.firewall.allowedTCPPorts = [
      8200
      8201
      cfg.inletPort
    ];

    environment.systemPackages = [ config.services.vault.package ];
    environment.variables = {
      VAULT_ADDR = "https://127.0.0.1:8200";
      VAULT_CACERT = "${trust}";
    };
  };
}
