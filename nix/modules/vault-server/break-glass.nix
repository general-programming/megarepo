# Counts logins of the break-glass account, for the alert in
# argocd/apps/infra/victoriametrics/sea1/alerts-openbao.yaml. That account is
# the only one on the userpass method (terraform/auth/openbao_break_glass.tf).
{
  lib,
  pkgs,
  config,
  ...
}:

let
  cfg = config.vaultServer;
  metricsDir = "/var/lib/openbao-snapshot-metrics";
in
{
  config = lib.mkIf cfg.enable {
    services.openbao.settings = {
      telemetry = {
        prometheus_retention_time = "24h";
        disable_hostname = true;
      };
      # Loopback only. The counters hold no secrets.
      listener.breakglass.telemetry.unauthenticated_metrics_access = true;
    };

    systemd.services.openbao-break-glass-watch = {
      description = "Count OpenBao break-glass logins";
      after = [ "openbao.service" ];
      path = [
        pkgs.curl
        pkgs.gawk
      ];
      serviceConfig = {
        Type = "oneshot";
        User = "openbao-snapshot";
        Group = "openbao-snapshot";
        ReadWritePaths = [ metricsDir ];
        CapabilityBoundingSet = "";
        NoNewPrivileges = true;
        PrivateDevices = true;
        PrivateTmp = true;
        ProtectHome = true;
        ProtectSystem = "strict";
        RestrictNamespaces = true;
        SystemCallArchitectures = "native";
      };
      script = ''
        raw=$(curl -fsS -m 10 --cacert ${config.environment.variables.VAULT_CACERT} \
          "https://127.0.0.1:${toString cfg.breakGlassPort}/v1/sys/metrics?format=prometheus")
        n=$(printf '%s\n' "$raw" | awk '/^vault_token_creation[{].*auth_method="userpass"/ { n += $NF } END { print n + 0 }')
        prom=$(mktemp ${metricsDir}/.XXXXXX)
        cat > "$prom" <<EOF
        # HELP openbao_break_glass_logins_total Logins of the break-glass account on this node since OpenBao started.
        # TYPE openbao_break_glass_logins_total counter
        openbao_break_glass_logins_total $n
        EOF
        chmod 0644 "$prom"
        mv "$prom" ${metricsDir}/openbao-break-glass.prom
      '';
    };

    systemd.timers.openbao-break-glass-watch = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "2min";
        OnUnitActiveSec = "1min";
        AccuracySec = "10s";
      };
    };
  };
}
