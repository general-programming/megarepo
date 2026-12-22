# Boot disk only. The data volume is deliberately absent, so a reinstall
# cannot format it.
{
  disko.devices.disk.boot = {
    type = "disk";
    device = "/dev/disk/by-id/wwn-0x605b5599ed644ba68fdb257793a4013f";
    content = {
      type = "gpt";
      partitions = {
        ESP = {
          size = "1G";
          type = "EF00";
          content = {
            type = "filesystem";
            format = "vfat";
            mountpoint = "/boot";
            mountOptions = [ "umask=0077" ];
          };
        };
        root = {
          size = "100%";
          content = {
            type = "filesystem";
            format = "ext4";
            mountpoint = "/";
          };
        };
      };
    };
  };
}
