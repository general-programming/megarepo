# Vault Agent with AppRole auth.
#
# The agent authenticates with role_id/secret_id files from
# vaultAgent.credentialsDir (seeded by `just provision` / `just rekey`),
# keeps a token sink in /run/vault-agent, and exposes a local caching
# proxy so services can talk to Vault without their own token.
#
# credentialsDir lives under /var/lib, which the impermanence module
# bind-mounts from /persist by default, so the AppRole pair survives
# reboots on impermanent machines too. Rendered templates should target
# /run so secrets never touch persistent disk.

{
  lib,
  pkgs,
  config,
  ...
}:

let
  cfg = config.vaultAgent;
  certDir = ./vault-server/certs;
  pinned = pkgs.concatText "vault-pinned.pem" (
    map (name: certDir + "/${name}") (lib.attrNames (builtins.readDir certDir))
  );
in
{
  options.vaultAgent = {
    enable = lib.mkEnableOption "Vault Agent with AppRole auth";

    address = lib.mkOption {
      type = lib.types.str;
      default = "https://vault-proxy.catgirls.dev:8200";
      description = "Address of the Vault server. The site resolver must answer this name with a Vault node (dns.refresh.localAddresses); public DNS only has the mTLS inlet.";
    };

    caCertFile = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = pinned;
      defaultText = lib.literalMD "the Vault nodes' pinned certificates";
      description = "CA bundle the agent verifies Vault against (null: system trust store).";
    };

    tlsSkipVerify = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Skip TLS verification. Only defensible against a loopback address.";
    };

    credentialsDir = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/vault-agent";
      description = "Directory holding the AppRole role_id/secret_id files.";
    };

    enableProxy = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Expose the local proxy. Any local process can use the agent's token through it.";
    };

    listenerAddress = lib.mkOption {
      type = lib.types.str;
      default = "127.0.0.1:8100";
      description = "Address of the local caching proxy listener.";
    };

    templates = lib.mkOption {
      type = lib.types.attrsOf (
        lib.types.submodule {
          options = {
            contents = lib.mkOption {
              type = lib.types.str;
              description = "consul-template contents rendering the secret.";
            };
            destination = lib.mkOption {
              type = lib.types.str;
              description = "Path the rendered secret is written to.";
            };
            perms = lib.mkOption {
              type = lib.types.str;
              default = "0600";
              description = "File mode of the rendered secret.";
            };
            command = lib.mkOption {
              type = lib.types.nullOr lib.types.str;
              default = null;
              description = "Command to run after the template is rendered.";
            };
          };
        }
      );
      default = { };
      description = "Secrets to render to disk, keyed by a friendly name.";
    };
  };

  config = lib.mkIf cfg.enable {
    services.vault-agent.instances.node.settings = {
      vault = {
        address = cfg.address;
      }
      // lib.optionalAttrs (cfg.caCertFile != null) { ca_cert = toString cfg.caCertFile; }
      // lib.optionalAttrs cfg.tlsSkipVerify { tls_skip_verify = true; };

      auto_auth = {
        method = [
          {
            type = "approle";
            config = {
              role_id_file_path = "${cfg.credentialsDir}/approle_id";
              secret_id_file_path = "${cfg.credentialsDir}/approle_secret";
              remove_secret_id_file_after_reading = false;
            };
          }
        ];

        sink = [
          {
            type = "file";
            config.path = "/run/vault-agent/token";
          }
        ];
      };

      template = lib.mapAttrsToList (
        _: t:
        {
          inherit (t) contents destination perms;
        }
        // lib.optionalAttrs (t.command != null) { command = t.command; }
      ) cfg.templates;
    }
    # The agent refuses an empty listener list, so leave the keys out.
    // lib.optionalAttrs cfg.enableProxy {
      cache.use_auto_auth_token = true;
      listener = [
        {
          type = "tcp";
          address = cfg.listenerAddress;
          tls_disable = true;
        }
      ];
    };

    systemd.tmpfiles.rules = [
      "d ${cfg.credentialsDir} 0700 root root"
    ];

    # Don't flap while the network (or Vault itself) is still coming up.
    systemd.services.vault-agent-node = {
      wants = [ "network-online.target" ];
      after = [ "network-online.target" ];
      startLimitIntervalSec = lib.mkForce 0;
      serviceConfig.RestartSec = "5s";
    };
  };
}
