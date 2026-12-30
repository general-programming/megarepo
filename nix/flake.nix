{
  inputs = {
      nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";

      # OpenBao alone, so a security release does not have to wait for (or drag
      # in) a fleet-wide nixpkgs bump. Only the Vault nodes evaluate it.
      nixpkgs-openbao.url = "github:NixOS/nixpkgs/nixpkgs-unstable";

      lix = {
        url = "git+https://git@git.lix.systems/lix-project/lix";
      };

      lix-module = {
        url = "git+https://git.lix.systems/lix-project/nixos-module";
        inputs.lix.follows = "lix";
        inputs.nixpkgs.follows = "nixpkgs";
      };

      disko = {
        url = "github:nix-community/disko";
        inputs.nixpkgs.follows = "nixpkgs";
      };

      comin.url = "github:nlewo/comin";
      comin.inputs.nixpkgs.follows = "nixpkgs";

      lanzaboote.url = "github:nix-community/lanzaboote";
      lanzaboote.inputs.nixpkgs.follows = "nixpkgs";

      nixos-hardware.url = "github:nixos/nixos-hardware";
      nixos-facter-modules.url = "github:numtide/nixos-facter-modules";

      nix-index-database.url = "github:nix-community/nix-index-database";
      nix-index-database.inputs.nixpkgs.follows = "nixpkgs";
  };

  outputs =
    {
      self,
      lix-module,
      nixpkgs,
      disko,
      nixos-facter-modules,
      ...
    }@inputs:
    {
      nixosConfigurations = {
        "proxmox" = self.lib.nixosSystem "proxmox";
        "sea1-core" = self.lib.nixosSystem "sea1-core";
        "sea420-core" = self.lib.nixosSystem "sea420-core";
        "hv0-egg-irl" = self.lib.nixosSystem "hv0-egg-irl";
        "oci-app-arm64-1" = self.lib.nixosSystem "oci-app-arm64-1";
        "sea1-vault-0" = self.lib.nixosSystem "sea1-vault-0";
        "sea420-vault-0" = self.lib.nixosSystem "sea420-vault-0";
      };

      nixosModules = {
        base = import ./machines/base.nix;
      };

      # `nix build ./nix#barf` — also what the dns and kea modules install.
      packages = nixpkgs.lib.genAttrs [ "x86_64-linux" "aarch64-linux" ] (system: rec {
        barf = nixpkgs.legacyPackages.${system}.callPackage ./pkgs/barf.nix { };
        default = barf;
      });

      # `nix flake check` only evaluates packages; as a check it gets built, so
      # CI catches a Go change that breaks the fleet before comin deploys it.
      checks = nixpkgs.lib.genAttrs [ "x86_64-linux" "aarch64-linux" ] (
        system:
        {
          inherit (self.packages.${system}) barf;
        }
        # nixosConfigurations are all x86_64, so this check only exists there.
        // nixpkgs.lib.optionalAttrs (system == "x86_64-linux") {
          sshd-ca-config =
            let
              pkgs = nixpkgs.legacyPackages.${system};
            in
            # Regression test for modules/ssh-ca: setting these through
            # `extraConfig` renders them *after* NixOS's own
            # `AuthorizedPrincipalsFile none`, and OpenSSH keeps the first value
            # for a keyword — so certificate auth silently failed while the
            # directive was visibly present in the file. Assert the effective
            # value, not merely that the line exists.
            pkgs.runCommand "check-sshd-ca-config" { } ''
              conf=${self.nixosConfigurations.sea1-core.config.environment.etc."ssh/sshd_config".source}

              n=$(grep -c '^AuthorizedPrincipalsFile ' "$conf" || true)
              if [ "$n" -ne 1 ]; then
                echo "expected exactly 1 AuthorizedPrincipalsFile, found $n:" >&2
                grep -n '^AuthorizedPrincipalsFile ' "$conf" >&2 || true
                exit 1
              fi

              grep -qx 'AuthorizedPrincipalsFile /etc/ssh/auth_principals/%u' "$conf" \
                || { echo "AuthorizedPrincipalsFile is not the CA principals path" >&2; exit 1; }
              grep -qx 'TrustedUserCAKeys /etc/ssh/vault_ca.pub' "$conf" \
                || { echo "TrustedUserCAKeys missing" >&2; exit 1; }

              touch $out
            '';

          # A two-voter raft has no spare: an activation that restarted
          # OpenBao on both nodes would stop the cluster.
          openbao-no-restart =
            let
              pkgs = nixpkgs.legacyPackages.${system};
              units = self.nixosConfigurations.sea1-vault-0.config.systemd.services;
            in
            assert !units.openbao.restartIfChanged;
            assert !(units.openbao.reloadIfChanged or false);
            # The old server is the way back; it must never start by itself.
            assert units.vault.wantedBy == [ ];
            pkgs.runCommand "check-openbao-no-restart" { } "touch $out";

          # OpenBao without a matching plugin starts fine and only the LDAP login
          # is gone. Ask the pinned pair for a login: reaching for the LDAP server
          # is the good answer, since the build has none.
          openbao-ldap-plugin =
            let
              pkgs = nixpkgs.legacyPackages.${system};
              cfg = self.nixosConfigurations.sea1-vault-0.config.services.openbao;
              ldap = nixpkgs.lib.findFirst (p: p.pluginName == "ldap") (throw "no ldap plugin") cfg.plugins;
              config = (pkgs.formats.json { }).generate "openbao.json" {
                inherit (cfg.settings) plugin;
                plugin_directory = "/build/plugins";
              };
            in
            pkgs.runCommand "check-openbao-ldap-plugin"
              {
                nativeBuildInputs = [
                  cfg.package
                  pkgs.curl
                ];
              }
              ''
                export HOME=/build BAO_ADDR=http://127.0.0.1:8200 BAO_TOKEN=root
                install -D ${nixpkgs.lib.getExe ldap} /build/plugins/${ldap.meta.mainProgram}
                bao server -dev -dev-root-token-id=root -config=${config} > log 2>&1 &
                for _ in $(seq 60); do bao status > /dev/null 2>&1 && break; sleep 1; done
                bao auth enable -plugin-version=latest ldap
                bao write auth/ldap/config url=ldap://127.0.0.1:1 userdn=dc=example
                answer=$(curl -s -d '{"password":"x"}' $BAO_ADDR/v1/auth/ldap/login/nobody)
                echo "$answer"
                case $answer in
                  *"error connecting to host"*) touch $out ;;
                  *) cat log; exit 1 ;;
                esac
              '';
        }
      );

      # Per-host installer ISOs carrying the host's network config and SSH
      # keys, so the live environment comes up reachable at the host's
      # address for nixos-anywhere. Build/upload via `just make-installer`.
      installerImages = builtins.mapAttrs (
        machineName: _: self.lib.installerSystem machineName
      ) self.nixosConfigurations;

      lib = {
        vars = {
          machines = import ./vars/machines.nix inputs;
        };

        nixosSystem =
          machineName: self.lib.nixosSystem' machineName ./machines/${machineName}/configuration.nix;

        nixosSystem' =
          machineName: machineModule:
          nixpkgs.lib.nixosSystem {
            modules = [
              { networking.hostName = machineName; }
              # inputs.sops-nix.nixosModules.default
              self.nixosModules.base
              machineModule
              lix-module.nixosModules.default
              (self.lib.nixosModule "lix-nocheck")
              inputs.nix-index-database.nixosModules.nix-index
            ];
            specialArgs = {
              inherit self inputs;
              vars = self.lib.vars;
              vars' = self.lib.vars.machines.${machineName} or { };
            };
          };

        nixosModule =
          # Return the path (not `import`) so the module system can
          # deduplicate a module that is imported from several places.
          name:
          if builtins.pathExists ./modules/${name}/default.nix then
            ./modules/${name}/default.nix
          else if builtins.pathExists ./modules/${name}.nix then
            ./modules/${name}.nix
          else
            throw "NixOS module '${name}' not found in modules directory";

        diskoConfiguration =
          machineName:
          import ./machines/${machineName}/disko.nix {
            inherit (nixpkgs) lib;
          };

        sdImageFromSystem = system: system.config.system.build.sdImage;

        # Minimal installer ISO for a machine: copies the evaluated
        # systemd-networkd config and root authorized keys out of the
        # host's nixosConfiguration so the live system boots with the
        # host's addressing and accepts the same SSH keys.
        installerSystem =
          machineName:
          let
            hostConfig = self.nixosConfigurations.${machineName}.config;
          in
          (nixpkgs.lib.nixosSystem {
            system = self.nixosConfigurations.${machineName}.pkgs.stdenv.hostPlatform.system;
            modules = [
              "${nixpkgs}/nixos/modules/installer/cd-dvd/installation-cd-minimal.nix"
              {
                networking.hostName = "${machineName}-installer";
                image.baseName = nixpkgs.lib.mkForce "${machineName}-installer";

                # The host's network identity.
                networking.useDHCP = nixpkgs.lib.mkForce hostConfig.networking.useDHCP;
                systemd.network = {
                  inherit (hostConfig.systemd.network) enable netdevs networks;
                };

                services.openssh.enable = true;
                users.users.root.openssh.authorizedKeys.keys =
                  hostConfig.users.users.root.openssh.authorizedKeys.keys;
              }
            ];
          }).config.system.build.isoImage;

        # machineNixpkgsSystem fetches the architecture (pkgs.system) for a
        # given machine.
        machineNixpkgsSystem = machineName: self.nixosConfigurations.${machineName}.config.nixpkgs.system;
      };
  };
}
