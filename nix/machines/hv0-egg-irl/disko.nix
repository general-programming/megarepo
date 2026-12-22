# hv0-egg-irl disks:
#   - 2x 256G SSDs -> zroot ZFS mirror (root, BIOS GRUB, unencrypted so the
#     box boots headless)
#   - 6x 1T SSDs   -> dpool raidz1, with a single native-encrypted dataset
#     (dpool/data, mounted at /data after vault-agent delivers the key)
#
# The ESP partition is created but unused on this R620 (legacy BIOS only);
# it is there so a future board swap can boot EFI without repartitioning.
{ lib, ... }:

let
  rootDisks = [
    "/dev/disk/by-id/ata-SAMSUNG_MZNLN256HMHQ-000L7_S2WDNX0J331323"
    "/dev/disk/by-id/ata-SAMSUNG_SSD_PM871b_M.2_2280_256GB_S3U0NF0JA44347"
  ];

  dataDisks = [
    "/dev/disk/by-id/ata-WDC_WDS100T2B0A-00SM50_1832B1805598"
    "/dev/disk/by-id/ata-Samsung_SSD_860_EVO_1TB_S3Z8NB0KB90992D"
    "/dev/disk/by-id/ata-Samsung_SSD_860_EVO_1TB_S3Z8NB0KB81968X"
    "/dev/disk/by-id/ata-Samsung_SSD_860_EVO_1TB_S3Z8NB0KB81980K"
    "/dev/disk/by-id/ata-Samsung_SSD_860_EVO_1TB_S3Z8NB0KB95154P"
    "/dev/disk/by-id/ata-Samsung_SSD_860_EVO_1TB_S3Z8NB0KA29357F"
  ];
in
{
  # 26.11 default; pools stay importable without -f as long as the hostid
  # matches the last importer, which is always this same machine.
  boot.zfs.forceImportRoot = false;

  disko.devices = {
    disk =
      lib.listToAttrs (
        lib.imap0 (i: device: {
          name = "root${toString i}";
          value = {
            type = "disk";
            device = device;
            content = {
              type = "gpt";
              partitions = {
                bios = {
                  name = "bios";
                  size = "1M";
                  type = "EF02";
                };
                esp = {
                  name = "ESP";
                  size = "512M";
                  type = "EF00";
                  content = {
                    type = "filesystem";
                    format = "vfat";
                    # Unused under BIOS; left unmounted for a future EFI move.
                    mountpoint = null;
                  };
                };
                zfs = {
                  name = "zfs";
                  size = "100%";
                  content = {
                    type = "zfs";
                    pool = "zroot";
                  };
                };
              };
            };
          };
        }) rootDisks
      )
      // lib.listToAttrs (
        lib.imap0 (i: device: {
          name = "data${toString i}";
          value = {
            type = "disk";
            device = device;
            content = {
              type = "gpt";
              partitions.zfs = {
                name = "zfs";
                size = "100%";
                content = {
                  type = "zfs";
                  pool = "dpool";
                };
              };
            };
          };
        }) dataDisks
      );

    zpool = {
      zroot = {
        type = "zpool";
        mode = "mirror";
        options = {
          ashift = "12";
          autotrim = "on";
          cachefile = "none";
        };
        rootFsOptions = {
          compression = "zstd";
          "com.sun:auto-snapshot" = "false";
        };
        mountpoint = "/";
        postCreateHook = "zfs list -t snapshot -H -o name | grep -E '^zroot@blank$' || zfs snapshot zroot@blank";
      };

      dpool = {
        type = "zpool";
        mode = "raidz1";
        options = {
          ashift = "12";
          autotrim = "on";
          cachefile = "none";
        };
        rootFsOptions = {
          compression = "zstd";
          "com.sun:auto-snapshot" = "false";
          mountpoint = "none";
        };
        datasets.data = {
          type = "zfs_fs";
          options = {
            encryption = "aes-256-gcm";
            keyformat = "passphrase";
            # Delivered at install time by nixos-anywhere --disk-encryption-keys
            # and at runtime by vault-agent (secret/machines/hv0-egg-irl/zfs).
            keylocation = "file:///run/vault-agent/dpool.key";
            mountpoint = "/data";
            # noauto (not off): explicit `zfs mount` must work, while the
            # fileSystems entry is overridden with noauto in configuration.nix
            # so boot doesn't try to mount before vault-agent delivers the key.
            canmount = "noauto";
            compression = "zstd";
          };
        };
      };
    };
  };
}
