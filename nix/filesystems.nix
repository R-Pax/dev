{ ... }:
{
  fileSystems."/" = {
    device = "/dev/disk/by-uuid/74dd8c4d-8038-45f4-a855-8598999a3a3e";
    fsType = "btrfs";
    options = [ "subvol=nixos" "compress=zstd:1" ];
  };
  fileSystems."/home" = {
    device = "/dev/disk/by-uuid/74dd8c4d-8038-45f4-a855-8598999a3a3e";
    fsType = "btrfs";
    options = [ "subvol=home" "compress=zstd:1" ];
  };
  fileSystems."/boot" = {
    device = "/dev/disk/by-uuid/795b2aac-0027-4227-b20b-78428deadfd8";
    fsType = "ext4";
  };
}
