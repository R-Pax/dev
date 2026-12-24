{ ... }:
{
  # UUIDs of the partitions created by the gravity-nixos installer image.
  fileSystems."/" = {
    device = "/dev/disk/by-uuid/a19e2784-eb45-4810-9e2b-480e5cc9d079";
    fsType = "btrfs";
    options = [ "subvol=nixos" "compress=zstd:1" "x-systemd.growfs" ];
  };
  fileSystems."/home" = {
    # Keep the persistent home subvolume mounted across system switches.
    neededForBoot = true;
    device = "/dev/disk/by-uuid/a19e2784-eb45-4810-9e2b-480e5cc9d079";
    fsType = "btrfs";
    options = [ "subvol=home" "compress=zstd:1" ];
  };
  fileSystems."/boot" = {
    device = "/dev/disk/by-uuid/8f7cef4d-d20c-4eae-adc7-456619632b8c";
    fsType = "ext4";
  };
}
