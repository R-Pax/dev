{ config, lib, pkgs, ... }:

let
  rootUuid = lib.removePrefix "/dev/disk/by-uuid/" config.fileSystems."/".device;
  bootUuid = lib.removePrefix "/dev/disk/by-uuid/" config.fileSystems."/boot".device;

  bootInstallHook = pkgs.writeShellScript "gravity-boot-install" ''
    set -euo pipefail
    export PATH="${pkgs.coreutils}/bin"
    toplevel="''${1:?expected the system toplevel as the first argument}"
    boot_dir="''${GRUB_BOOT_DIR:-/boot}"
    entry_dir="$boot_dir/gravity"

    mkdir -p "$entry_dir" "$boot_dir/grub2"
    install -m 0644 "$(readlink -f "$toplevel/kernel")" "$entry_dir/Image"
    install -m 0644 "$(readlink -f "$toplevel/initrd")" "$entry_dir/initrd"

    kernel_params="$(tr '\n' ' ' < "$toplevel/kernel-params")"

    cat > "$boot_dir/grub2/grub.cfg" <<EOF_GRUB
    set default=0
    set timeout=5
    menuentry 'NixOS 26.05 (Gravity kernel)' --id 'nixos' {
        search --no-floppy --fs-uuid --set=boot ${bootUuid}
        set root=\$boot
        linux /gravity/Image root=UUID=${rootUuid} rootfstype=btrfs rootflags=subvol=nixos,compress=zstd:1 rw init=$toplevel/init $kernel_params
        initrd /gravity/initrd
    }
    EOF_GRUB
  '';
in
{
  boot.loader.external.enable = true;
  boot.loader.external.installHook = bootInstallHook;

  boot.kernelParams = [ "appledrm.hdmi_audio=1" ];
}
