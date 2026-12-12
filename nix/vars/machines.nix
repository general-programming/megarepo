{ nixpkgs, ... }:

let
  base = {
    ports = {
      comin-exporter = 41001;
    };
  };
in

nixpkgs.lib.mapAttrs (_: nixpkgs.lib.attrsets.recursiveUpdate base) {
  _ = { };
  sea1-core = {
    machineID = "0f72ad909d2ad7732a0b7865697e89cf";
  };
  fmt2-core = {
    machineID = "8b216aac9ac44002aacf262aacca1081";
  };
  sea420-core = {
    # Carried over from the Ubuntu CT so comin's machine-id scoping stays
    # stable across the reprovision.
    machineID = "ffdb6b1194364f13b6a27e25df5a1303";
  };
  sea1-vault-0 = {
    machineID = "f7b47241df0e4cceb1fb6b3daa42f5f3";
  };
  sea420-vault-0 = {
    machineID = "4f9508c25f9c460f965708f83ac649ea";
  };
}
