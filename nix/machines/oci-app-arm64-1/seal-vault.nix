# Transit unseal provider for sea1-vault-0 and sea420-vault-0. Losing
# /data/vault means neither can ever unseal again after a restart.
{ pkgs, ... }:

{
  services.vault = {
    enable = true;
    package = pkgs.vault-bin;
    address = "0.0.0.0:8200";
    tlsCertFile = "/data/vault/tls/tls.crt";
    tlsKeyFile = "/data/vault/tls/tls.key";
    storageBackend = "file";
    storagePath = "/data/vault/data";
    # Unsealed by OCI KMS through the instance's own identity: no credential
    # here, but it only works on this instance.
    extraConfig = ''
      ui = true
      api_addr = "https://10.1.1.132:8200"
      disable_mlock = true
      seal "ocikms" {
        key_id              = "ocid1.key.oc1.iad.dvshc3qlaabsc.abuwcljsask6l3d5oqywcsqdb26ea4yvffzf7wi4oquy3gjrhwt3jv7wkfpq"
        crypto_endpoint     = "https://dvshc3qlaabsc-crypto.kms.us-ashburn-1.oraclecloud.com"
        management_endpoint = "https://dvshc3qlaabsc-management.kms.us-ashburn-1.oraclecloud.com"
        auth_type_api_key   = "false"
      }
    '';
  };

  systemd.services.vault = {
    wants = [ "network-online.target" ];
    after = [ "network-online.target" ];
    unitConfig.RequiresMountsFor = [ "/data/vault" ];
    # Keep retrying while the network comes up instead of failing for good.
    startLimitIntervalSec = pkgs.lib.mkForce 0;
    serviceConfig.RestartSec = "5s";
    # Its audit device writes here, and it refuses to unseal if it cannot.
    serviceConfig.LogsDirectory = "vault";
    serviceConfig.LogsDirectoryMode = "0750";
    serviceConfig.ExecStartPre = [
      "+${pkgs.coreutils}/bin/chown -R vault:vault /data/vault"
    ];
  };

  services.logrotate.settings.vault = {
    files = "/var/log/vault/*.log";
    su = "vault vault";
    frequency = "weekly";
    rotate = 12;
    compress = true;
    delaycompress = true;
    missingok = true;
    notifempty = true;
    postrotate = "${pkgs.systemd}/bin/systemctl kill --signal=HUP vault.service";
  };

  environment.systemPackages = [ pkgs.vault-bin ];
}
