# Dell PowerEdge R620 (12th-gen, legacy BIOS only).
{ modulesPath, inputs, ... }:

let
  inherit (inputs)
    nixos-hardware
    ;
in

{
  imports = [
    nixos-hardware.nixosModules.common-cpu-intel
    nixos-hardware.nixosModules.common-pc-ssd
  ];

  boot.initrd.availableKernelModules = [
    "ahci"
    "sd_mod"
    "sr_mod"
    "usb_storage"
    "xhci_pci"
    "ehci_pci"
    "uhci_hcd"
    "mpt3sas"
    "megaraid_sas"
  ];
  boot.initrd.kernelModules = [ ];
  boot.kernelModules = [
    "ipmi_si"
    "ipmi_devintf"
  ];
  boot.extraModulePackages = [ ];
}
