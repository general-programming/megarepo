# VictoriaMetrics, and the ArchiveTeam stream readers that feed it.
{ lib, pkgs, ... }:

let
  readers = [
    "archivebot"
    "tracker"
  ];
  image = name: "docker.io/library/go-at-logstream-stream-${name}:latest";
in
{
  users.users.victoriametrics = {
    isSystemUser = true;
    group = "victoriametrics";
  };
  users.groups.victoriametrics = { };

  # The source left this repo in d456b49e; the images only exist as archives
  # on the data volume.
  virtualisation.oci-containers.backend = "podman";
  virtualisation.oci-containers.containers = lib.genAttrs' readers (
    name:
    lib.nameValuePair "logstream-${name}" {
      image = "${image name}";
      pull = "never";
      extraOptions = [ "--network=host" ];
      environment = {
        WORKER_TYPE = name;
        INFLUXDB_HOST = "http://127.0.0.1:8428";
        PUSH_INFLUX = "true";
      };
    }
  );

  systemd.services = {
    victoriametrics = {
      description = "VictoriaMetrics";
      wantedBy = [ "multi-user.target" ];
      after = [ "network.target" ];
      unitConfig.RequiresMountsFor = [ "/data/victoriametrics" ];
      serviceConfig = {
        User = "victoriametrics";
        Group = "victoriametrics";
        ExecStartPre = "+${pkgs.coreutils}/bin/chown -R victoriametrics:victoriametrics /data/victoriametrics";
        # A bare number is months.
        ExecStart = lib.concatStringsSep " " [
          "${pkgs.victoriametrics}/bin/victoria-metrics"
          "-storageDataPath=/data/victoriametrics"
          "-httpListenAddr=:8428"
          "-retentionPeriod=12"
          "-usePromCompatibleNaming"
          "-selfScrapeInterval=15s"
        ];
        Restart = "always";
        RestartSec = 5;
        # Flushing takes a while; a kill would cost the last few seconds of data.
        TimeoutStopSec = 120;
        LimitNOFILE = 1048576;
        ProtectSystem = "strict";
        ReadWritePaths = [ "/data/victoriametrics" ];
        ProtectHome = true;
        PrivateTmp = true;
        NoNewPrivileges = true;
      };
    };
  }
  // lib.genAttrs' readers (
    name:
    lib.nameValuePair "podman-logstream-${name}" {
      after = [ "victoriametrics.service" ];
      unitConfig.RequiresMountsFor = [ "/data/images" ];
      # The reader exits cleanly when the feed hangs up, so on-failure misses it.
      serviceConfig.Restart = lib.mkForce "always";
      serviceConfig.RestartSec = 10;
      startLimitIntervalSec = 0;
      preStart = lib.mkBefore ''
        ${pkgs.podman}/bin/podman image exists ${image name} ||
          ${pkgs.podman}/bin/podman load -i /data/images/logstream-${name}.tar
      '';
    }
  );
}
