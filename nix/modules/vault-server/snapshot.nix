# Daily raft snapshot, kept on the node, with its age exported for the alert in
# argocd/apps/infra/victoriametrics/sea1/alerts-openbao.yaml.
{
  lib,
  pkgs,
  config,
  ...
}:

let
  cfg = config.vaultServer.snapshot;
  user = "openbao-snapshot";
  metricsDir = "/var/lib/openbao-snapshot-metrics";
in
{
  options.vaultServer.snapshot = {
    keep = lib.mkOption {
      type = lib.types.ints.positive;
      default = 14;
      description = "Snapshots to keep on the node, one a day.";
    };

    directory = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/openbao-snapshots";
      readOnly = true;
      description = "Where the snapshots are kept.";
    };

    credentialsDir = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/openbao-snapshot-approle";
      description = "Seeded role_id and secret_id of the AppRole openbao-snapshot (`just snapshot-key`).";
    };
  };

  config = lib.mkIf config.vaultServer.enable {
    users.users.${user} = {
      isSystemUser = true;
      group = user;
    };
    users.groups.${user} = { };

    systemd.tmpfiles.rules = [
      "d ${cfg.credentialsDir} 0700 root root"
      "d ${metricsDir} 0755 ${user} ${user}"
    ];

    systemd.services.openbao-snapshot = {
      description = "OpenBao raft snapshot";
      after = [ "openbao.service" ];
      path = [
        config.services.openbao.package
        pkgs.gnutar
        pkgs.gzip
        pkgs.jq
      ];
      environment = {
        BAO_ADDR = "https://127.0.0.1:8200";
        BAO_CACERT = config.environment.variables.VAULT_CACERT;
        HOME = "%T";
      };
      # A failed run tries again; the alert covers the case that none succeeds.
      startLimitIntervalSec = 0;
      serviceConfig = {
        Type = "oneshot";
        User = user;
        Group = user;
        Restart = "on-failure";
        RestartSec = "15min";
        TimeoutStartSec = "10min";
        LoadCredential = [
          "role_id:${cfg.credentialsDir}/role_id"
          "secret_id:${cfg.credentialsDir}/secret_id"
        ];
        StateDirectory = baseNameOf cfg.directory;
        StateDirectoryMode = "0700";
        UMask = "0077";
        ReadWritePaths = [ metricsDir ];
        CapabilityBoundingSet = "";
        LockPersonality = true;
        NoNewPrivileges = true;
        PrivateDevices = true;
        PrivateTmp = true;
        ProtectControlGroups = true;
        ProtectHome = true;
        ProtectKernelModules = true;
        ProtectKernelTunables = true;
        ProtectSystem = "strict";
        RestrictAddressFamilies = [
          "AF_INET"
          "AF_INET6"
          "AF_UNIX"
        ];
        RestrictNamespaces = true;
        SystemCallArchitectures = "native";
      };
      script = ''
        cd ${cfg.directory}
        rm -f .partial-*

        BAO_TOKEN=$(jq -n \
          --rawfile r "$CREDENTIALS_DIRECTORY/role_id" \
          --rawfile s "$CREDENTIALS_DIRECTORY/secret_id" \
          '{role_id: ($r | rtrimstr("\n")), secret_id: ($s | rtrimstr("\n"))}' \
          | bao write -field=token auth/approle/login -)
        export BAO_TOKEN

        new=openbao-$(date -u +%Y%m%dT%H%M%SZ).snap
        bao operator raft snapshot save ".partial-$new"

        check=$(mktemp -d)
        tar -xzf ".partial-$new" -C "$check"
        (cd "$check" && sha256sum --quiet -c SHA256SUMS)
        mv ".partial-$new" "$new"

        # The names sort by time.
        ls -1 openbao-*.snap | head -n -${toString cfg.keep} | xargs -r rm --

        prom=$(mktemp ${metricsDir}/.XXXXXX)
        cat > "$prom" <<EOF
        # HELP openbao_snapshot_last_success_timestamp_seconds When the newest raft snapshot on this node was taken.
        # TYPE openbao_snapshot_last_success_timestamp_seconds gauge
        openbao_snapshot_last_success_timestamp_seconds $(stat -c %Y "$new")
        # HELP openbao_snapshot_size_bytes Size of the newest raft snapshot on this node.
        # TYPE openbao_snapshot_size_bytes gauge
        openbao_snapshot_size_bytes $(stat -c %s "$new")
        EOF
        chmod 0644 "$prom"
        mv "$prom" ${metricsDir}/openbao-snapshot.prom
      '';
    };

    systemd.timers.openbao-snapshot = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = "*-*-* 03:30";
        RandomizedDelaySec = "30min";
        Persistent = true;
      };
    };

    services.prometheus.exporters.node.extraFlags = [
      "--collector.textfile.directory=${metricsDir}"
    ];
  };
}
