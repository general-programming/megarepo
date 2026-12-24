{ pkgs, lib, config, inputs, ... }:

let
  # nixpkgs' pulumi-bin lags upstream releases; track the latest official
  # release directly instead of waiting on nixpkgs to catch up. Bump
  # pulumiVersion + re-prefetch pulumiHashes (`nix store prefetch-file
  # --json <url>`) to update.
  pulumiVersion = "3.251.0";
  pulumiHashes = {
    x86_64-linux = "sha256-0agIs+S0vS+58O2/K1Je4VosIRTOT/iUtKXUmYZ/xAQ=";
    aarch64-linux = "sha256-O/tEGrwUJuaD3NTDS8tuXPAefS2eZ6WOC4/tvrt2yzA=";
    x86_64-darwin = "sha256-qNACo0F9c+yOCUsiv+ZwLVzcz+Rj00jJyIR2De+kdHE=";
    aarch64-darwin = "sha256-twOGn3E8oH+FC/FQ0zh5EmRPia25KD5ZXP7jj6fvhC4=";
  };
  pulumiPlatform = {
    x86_64-linux = "linux-x64";
    aarch64-linux = "linux-arm64";
    x86_64-darwin = "darwin-x64";
    aarch64-darwin = "darwin-arm64";
  }.${pkgs.stdenv.hostPlatform.system};

  pulumi-latest = pkgs.stdenv.mkDerivation {
    pname = "pulumi";
    version = pulumiVersion;

    src = pkgs.fetchurl {
      url = "https://github.com/pulumi/pulumi/releases/download/v${pulumiVersion}/pulumi-v${pulumiVersion}-${pulumiPlatform}.tar.gz";
      hash = pulumiHashes.${pkgs.stdenv.hostPlatform.system};
    };

    nativeBuildInputs = [ pkgs.makeWrapper ]
      ++ lib.optionals pkgs.stdenv.hostPlatform.isLinux [ pkgs.autoPatchelfHook ];
    buildInputs = lib.optionals pkgs.stdenv.hostPlatform.isLinux [ pkgs.stdenv.cc.cc.lib ];

    installPhase = ''
      mkdir -p $out/bin
      install -m755 * $out/bin/
    '' + lib.optionalString pkgs.stdenv.hostPlatform.isLinux ''
      wrapProgram $out/bin/pulumi --set LD_LIBRARY_PATH "${lib.getLib pkgs.stdenv.cc.cc}/lib"
    '';

    meta = {
      description = "Pulumi CLI, tracked at the latest upstream release (not nixpkgs)";
      homepage = "https://www.pulumi.com/";
      license = lib.licenses.asl20;
      platforms = builtins.attrNames pulumiHashes;
    };
  };

  # Pinned to the version the Talos nodes run (nixpkgs lags); config rendering and
  # rotate-ca need a matching client. Bump talosctlVersion + talosctlHashes together.
  talosctlVersion = "1.14.9";
  talosctlHashes = {
    x86_64-linux = "sha256-CKkJ1E8BuegIc0zvTQbIlouYxFGK8qJvmLy9IcfhEvg=";
    aarch64-linux = "sha256-51RQZhuMOoFCcv7rtzwgar5sNaahTnriQRugrO+DUSk=";
    x86_64-darwin = "sha256-wMMg1bl24y1GqNsfc68BokbClUJKV0coCznc8vN2T20=";
    aarch64-darwin = "sha256-KiRSZW4n4CHjR7W3HDZxDFnsZgwNnNNCEl0Lid+bg+o=";
  };
  talosctlPlatform = {
    x86_64-linux = "linux-amd64";
    aarch64-linux = "linux-arm64";
    x86_64-darwin = "darwin-amd64";
    aarch64-darwin = "darwin-arm64";
  }.${pkgs.stdenv.hostPlatform.system};

  talosctl-pinned = pkgs.stdenvNoCC.mkDerivation {
    pname = "talosctl";
    version = talosctlVersion;

    src = pkgs.fetchurl {
      url = "https://github.com/siderolabs/talos/releases/download/v${talosctlVersion}/talosctl-${talosctlPlatform}";
      hash = talosctlHashes.${pkgs.stdenv.hostPlatform.system};
    };

    dontUnpack = true;
    dontFixup = true;
    installPhase = ''
      install -Dm755 $src $out/bin/talosctl
    '';

    meta = {
      description = "talosctl release binary, pinned to the cluster's Talos version";
      homepage = "https://github.com/siderolabs/talos";
      license = lib.licenses.mpl20;
      platforms = builtins.attrNames talosctlHashes;
    };
  };
in
{
  # https://devenv.sh/basics/
  env.GREET = "devenv";

  # LDAP login to Vault, token in ~/.vault-token. Calls vault-bin by path:
  # OpenBao's CLI has no ldap method and is what a `vault` alias often points at.
  scripts.vault-login = {
    description = "vault-login [user]: LDAP login to $VAULT_ADDR (user defaults to $VAULT_LDAP_USER, then $USER)";
    exec = ''
      user="''${1:-''${VAULT_LDAP_USER:-$USER}}"
      exec ${pkgs.vault-bin}/bin/vault login -method=ldap username="$user" "''${@:2}"
    '';
  };

  # https://devenv.sh/packages/
  packages = with pkgs; [
    coder
    git
    talosctl-pinned
    kubevirt
    # machine provisioning (nix/justfile)
    attic-client
    just
    vault-bin
    pulumi-latest
    # vmalert + vmalert-tool (argocd/apps/infra/victoriametrics/tests)
    victoriametrics
  ];

  # https://devenv.sh/languages/python/
  languages.python = {
    enable = true;
    venv.enable = true;
    uv = {
      enable = true;
      sync.enable = true;
    };
  };
}
