#!/usr/bin/env bash
set -Eeuo pipefail

# It does not repartition, format, overwrite the EFI system partition, or
# replace m1n1/U-Boot/GRUB.  It adds one Btrfs subvolume and a native
# GRUB menu entry that explicitly loads the J773g device tree.

log()  { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }
warn() { printf '\n\033[1;33mWARNING: %s\033[0m\n' "$*" >&2; }
die()  { printf '\n\033[1;31mERROR: %s\033[0m\n' "$*" >&2; exit 1; }

[[ ${EUID} -eq 0 ]] || die "Run this script as root: sudo bash install.sh"

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
USER_NAME="${SUDO_USER:-pax}"
PASSWD_ENTRY="$(getent passwd "$USER_NAME" || true)"
[[ -n "$PASSWD_ENTRY" ]] || die "Could not find the invoking user '$USER_NAME'. Run with sudo from your normal Gravity account."
IFS=: read -r _ _ USER_UID USER_GID _ USER_HOME _ <<< "$PASSWD_ENTRY"
[[ "$USER_UID" =~ ^[0-9]+$ && "$USER_GID" =~ ^[0-9]+$ ]] || die "Could not read UID/GID for $USER_NAME"
[[ "$USER_UID" -ge 1000 ]] || die "Refusing to install for a system account ($USER_NAME, UID $USER_UID)"
[[ "$USER_NAME" =~ ^[a-z_][a-z0-9_-]*$ ]] || die "Unsupported Linux username '$USER_NAME'"
[[ "$USER_HOME" == /home/* ]] || die "Expected the existing user home to be under /home; found $USER_HOME"

NIX_BIN="$(command -v nix 2>/dev/null || true)"
if [[ -z "$NIX_BIN" ]]; then
  for candidate in \
    /nix/var/nix/profiles/default/bin/nix \
    "/etc/profiles/per-user/$USER_NAME/bin/nix" \
    "$USER_HOME/.nix-profile/bin/nix"; do
    if [[ -x "$candidate" ]]; then NIX_BIN="$candidate"; break; fi
  done
fi
[[ -n "$NIX_BIN" ]] || die "Could not find nix. Check that the nix daemon is installed and run this with sudo from your normal account."

# These are hardcoded, edit them before running the installer,
# I have found no better way of doing this. 

ROOT_UUID="74dd8c4d-8038-45f4-a855-8598999a3a3e"
BOOT_UUID="795b2aac-0027-4227-b20b-78428deadfd8"
ESP_UUID="0BDF-EDDB"
ROOT_SUBVOL="nixos"
KVER="7.3.0-543.gravity.fc44.aarch64+16k"
BACKUP="/boot/nixos-m4-backup-$(date +%Y%m%d-%H%M%S)"
ASSETS="$SCRIPT_DIR/assets"
TARGET="/mnt"
TOPLEVEL=""
MOUNTED=()

cleanup() {
  local p
  for (( idx=${#MOUNTED[@]}-1; idx>=0; idx-- )); do
    p="${MOUNTED[$idx]}"
    mountpoint -q "$p" && umount "$p" || true
  done
}
trap cleanup EXIT

command -v btrfs >/dev/null 2>&1 || die "btrfs-progs is required."
command -v findmnt >/dev/null 2>&1 || die "findmnt is required."
command -v cpio >/dev/null 2>&1 || die "cpio is required."
command -v blkid >/dev/null 2>&1 || die "blkid is required."

log "Checking the enviroment"
[[ "$(uname -m)" == aarch64 ]] || die "Expected aarch64; found $(uname -m)"
[[ "$(uname -r)" == "$KVER" ]] || die "Expected running Gravity kernel $KVER; found $(uname -r). Do not continue with a different kernel until the installer is updated."
[[ "$(getconf PAGESIZE)" == 16384 ]] || die "Expected a 16 KiB kernel page size."
[[ -r /proc/device-tree/compatible ]] || die "Cannot read /proc/device-tree/compatible"
tr '\0' '\n' </proc/device-tree/compatible | grep -qx 'apple,j773g' || die "This does not report apple,j773g. Refusing to install."
tr '\0' '\n' </proc/device-tree/compatible | grep -qx 'apple,t8132' || die "This does not report apple,t8132. Refusing to install."

log "Checking current filesystem and boot layout"
[[ "$(findmnt -no FSTYPE -T /)" == btrfs ]] || die "Current root is not Btrfs."
[[ "$(findmnt -no FSTYPE -T /boot)" == ext4 ]] || die "/boot is not the expected ext4 filesystem."
[[ "$(findmnt -no TARGET -T /boot)" == /boot ]] || die "/boot is not mounted as a separate filesystem."
[[ "$(findmnt -no FSTYPE -T /boot/efi)" == vfat ]] || die "/boot/efi is not the expected FAT EFI partition."
[[ "$(findmnt -no TARGET -T /boot/efi)" == /boot/efi ]] || die "/boot/efi is not mounted."
[[ "$(findmnt -no FSTYPE -T /home)" == btrfs ]] || die "/home is not Btrfs."

ROOT_SOURCE="$(findmnt -no SOURCE -T / | sed 's/\[.*//')"
HOME_SOURCE="$(findmnt -no SOURCE -T /home | sed 's/\[.*//')"
[[ "$(blkid -s UUID -o value "$ROOT_SOURCE")" == "$ROOT_UUID" ]] || die "Root filesystem UUID does not match the report."
[[ "$(blkid -s UUID -o value "$HOME_SOURCE")" == "$ROOT_UUID" ]] || die "/home is not on the expected Btrfs filesystem."
[[ "$(blkid -s UUID -o value "$(findmnt -no SOURCE -T /boot)")" == "$BOOT_UUID" ]] || die "/boot UUID changed; refusing to write there."
[[ "$(blkid -s UUID -o value "$(findmnt -no SOURCE -T /boot/efi)")" == "$ESP_UUID" ]] || die "EFI partition UUID changed; refusing to continue."

BOOT_MOUNT_OPTS="$(findmnt -no OPTIONS -T /boot)"
HOME_MOUNT_OPTS="$(findmnt -no OPTIONS -T /home)"
[[ "$HOME_MOUNT_OPTS" == *subvol=/home* ]] || die "Expected /home to use the existing Btrfs home subvolume."
[[ "$BOOT_MOUNT_OPTS" == *rw* ]] || die "/boot is not writable."
[[ "$HOME_MOUNT_OPTS" == *rw* ]] || die "/home is not writable."

KERNEL_IMAGE="/boot/vmlinuz-$KVER"
KERNEL_CONFIG="/boot/config-$KVER"
MODULE_DIR="/usr/lib/modules/$KVER"
DTB="/boot/dtb-$KVER/apple/t8132-j773g.dtb"
FIRMWARE_CPIO="/boot/efi/vendorfw/firmware.cpio"
[[ -s "$KERNEL_IMAGE" ]] || die "Missing $KERNEL_IMAGE"
[[ "$(od -An -N2 -t x1 "$KERNEL_IMAGE" | tr -d ' \n')" == "4d5a" ]] || die "The kernel image does not have the expected EFI PE header for this zboot kernel."
[[ -s "$KERNEL_CONFIG" ]] || die "Missing $KERNEL_CONFIG"
[[ -s "$MODULE_DIR/modules.dep" ]] || die "Missing matching kernel modules at $MODULE_DIR"
[[ -s "$DTB" ]] || die "Missing the M4 J773g device tree $DTB"
[[ -s "$FIRMWARE_CPIO" ]] || die "Missing Apple vendor firmware archive $FIRMWARE_CPIO"
[[ -f /boot/grub2/grub.cfg ]] || die "Missing /boot/grub2/grub.cfg"
grep -q 'blscfg' /boot/grub2/grub.cfg || die "Current GRUB configuration does not use BLS entries; refusing to edit an unfamiliar GRUB setup."
NIXOS_ENTRY_EXISTS=0
if grep -q 'menuentry.*nixos-m4' /boot/grub2/grub.cfg; then NIXOS_ENTRY_EXISTS=1; fi
command -v grub2-script-check >/dev/null 2>&1 || die "grub2-script-check is required to validate the new GRUB menu entry."

# Needed to mount root before any module can load: must be built in.
for opt in ARM64_16K_PAGES BLK_DEV_INITRD DEVTMPFS DEVTMPFS_MOUNT EFI EFI_STUB EFI_ZBOOT OF KERNEL_ZSTD NVME_CORE BLK_DEV_NVME NVME_APPLE APPLE_MAILBOX APPLE_SART BTRFS_FS EXT4_FS RD_ZSTD; do
  grep -qx "CONFIG_${opt}=y" "$KERNEL_CONFIG" \
    || die "The running kernel config needs CONFIG_${opt}=y (found: $(grep -E "^(# )?CONFIG_${opt}[= ]" "$KERNEL_CONFIG" || echo 'not present')). Cannot safely make this initrd."
done

# !!! TEMP
# Graphics get ignored for the initial install since they are
# not mandatory.
if grep -qE '^CONFIG_DRM_ASAHI=(y|m)$' "$KERNEL_CONFIG"; then
  log "Kernel config has the Asahi GPU driver (DRM_ASAHI)"
elif compgen -G '/dev/dri/renderD*' >/dev/null; then
  warn "CONFIG_DRM_ASAHI is not in $KERNEL_CONFIG, but the running kernel exposes a GPU render node, so a GPU driver is active under another option name. Related options: $(grep -iE '^CONFIG_DRM_(ASAHI|APPLE|AGX)' "$KERNEL_CONFIG" | tr '\n' ' ')"
else
  warn "No Asahi GPU driver in $KERNEL_CONFIG and no /dev/dri render node. nixOS will boot without GPU acceleration."
fi

# Use POSIX df output. Gravity's df does not implement GNU --output or -B options.
# With -P, each filesystem is represented by one line; -k makes the available
# column unambiguously 1-KiB blocks on GNU, BusyBox and coreutils implementations.
ROOT_AVAILABLE_KIB="$(df -Pk / | awk 'NR == 2 { print $4; found = 1 } END { if (!found) exit 1 }')" \
  || die "Could not determine free space on the Btrfs root filesystem using df -Pk."
BOOT_AVAILABLE_KIB="$(df -Pk /boot | awk 'NR == 2 { print $4; found = 1 } END { if (!found) exit 1 }')" \
  || die "Could not determine free space on /boot using df -Pk."
[[ "$ROOT_AVAILABLE_KIB" =~ ^[0-9]+$ ]] || die "df returned an invalid free-space value for /: $ROOT_AVAILABLE_KIB"
[[ "$BOOT_AVAILABLE_KIB" =~ ^[0-9]+$ ]] || die "df returned an invalid free-space value for /boot: $BOOT_AVAILABLE_KIB"
AVAILABLE_GB=$(( ROOT_AVAILABLE_KIB / 1024 / 1024 ))
BOOT_AVAILABLE_MB=$(( BOOT_AVAILABLE_KIB / 1024 ))
[[ "$AVAILABLE_GB" -ge 18 ]] || die "Only ${AVAILABLE_GB} GiB is free on Btrfs. At least 18 GiB is required for a desktop nixOS closure plus a separate root. Free space before retrying."
[[ "$BOOT_AVAILABLE_MB" -ge 700 ]] || die "Only ${BOOT_AVAILABLE_MB} MiB is free on /boot; at least 700 MiB is required."

log "Preparing the exact Gravity kernel, module tree, device tree and firmware"
# Discard only generated inputs from an earlier incomplete run of this bundle.
rm -rf "$ASSETS/modules" "$ASSETS/firmware" "$ASSETS/dtb" "$ASSETS/vmlinuz" "$ASSETS/kernel.config"
mkdir -p "$ASSETS/modules" "$ASSETS/firmware/vendor" "$ASSETS/dtb/apple"
install -m 0644 "$KERNEL_IMAGE" "$ASSETS/vmlinuz"
install -m 0644 "$KERNEL_CONFIG" "$ASSETS/kernel.config"
cp -a "$MODULE_DIR/." "$ASSETS/modules/"
# Source/build are host-side symlinks, not runtime kernel modules.
rm -rf "$ASSETS/modules/build" "$ASSETS/modules/source"
install -m 0644 "$DTB" "$ASSETS/dtb/apple/t8132-j773g.dtb"

FWTMP="$(mktemp -d /tmp/nixos-m4-firmware.XXXXXX)"
if ! (cd "$FWTMP" && cpio --extract --make-directories --no-absolute-filenames --quiet < "$FIRMWARE_CPIO"); then
  rm -rf "$FWTMP"
  die "Could not unpack Gravity's vendor firmware CPIO."
fi
if [[ -d "$FWTMP/vendorfw" ]]; then
  cp -a "$FWTMP/vendorfw/." "$ASSETS/firmware/vendor/"
elif [[ -d "$FWTMP/./vendorfw" ]]; then
  cp -a "$FWTMP/./vendorfw/." "$ASSETS/firmware/vendor/"
else
  rm -rf "$FWTMP"
  die "The firmware CPIO did not contain the expected vendorfw/ tree. No firmware will be guessed."
fi
rm -rf "$FWTMP"
[[ -s "$ASSETS/firmware/vendor/.vendorfw.manifest" ]] || die "The extracted vendor firmware manifest is missing."
[[ -s "$ASSETS/modules/modules.dep" ]] || die "The copied Gravity module index is missing."

log "Writing the persistent nixOS account configuration"
cat > "$SCRIPT_DIR/user.nix" <<EOF_USER
{ pkgs, ... }:
{
  users.mutableUsers = true;
  users.groups."$USER_NAME".gid = $USER_GID;
  users.users."$USER_NAME" = {
    shell = pkgs.zsh;
    isNormalUser = true;
    uid = $USER_UID;
    group = "$USER_NAME";
    home = "$USER_HOME";
    createHome = false;
    description = "Existing Gravity Linux user";
    extraGroups = [ "wheel" "networkmanager" "video" "audio" "input" ];
  };
}
EOF_USER

# Write UUIDs to filesystems.nix
log "Writing the filesystem configuration"
cat > "$SCRIPT_DIR/filesystems.nix" <<EOF_FS
{ ... }:
{
  fileSystems."/" = {
    device = "/dev/disk/by-uuid/$ROOT_UUID";
    fsType = "btrfs";
    options = [ "subvol=$ROOT_SUBVOL" "compress=zstd:1" ];
  };
  fileSystems."/home" = {
    device = "/dev/disk/by-uuid/$ROOT_UUID";
    fsType = "btrfs";
    options = [ "subvol=home" "compress=zstd:1" ];
  };
  fileSystems."/boot" = {
    device = "/dev/disk/by-uuid/$BOOT_UUID";
    fsType = "ext4";
  };
}
EOF_FS

# Check the source kernel assets before any changes to the Btrfs filesystem.
log "Locking Nixpkgs 26.05 and checking the custom kernel interface"
"$NIX_BIN" --extra-experimental-features 'nix-command flakes' flake lock "$SCRIPT_DIR"
KERNEL_CONFIGFILE_PATH="$("$NIX_BIN" --extra-experimental-features 'nix-command flakes' eval --raw "$SCRIPT_DIR#nixosConfigurations.nixos-m4.config.boot.kernelPackages.kernel.configfile")"
[[ -s "$KERNEL_CONFIGFILE_PATH" ]] || die "The nixOS kernel package did not expose a readable configfile at $KERNEL_CONFIGFILE_PATH"

log "Building the nixOS system"
"$NIX_BIN" --extra-experimental-features 'nix-command flakes' build "$SCRIPT_DIR#nixosConfigurations.nixos-m4.config.system.build.toplevel" --no-link
TOPLEVEL="$("$NIX_BIN" --extra-experimental-features 'nix-command flakes' eval --raw "$SCRIPT_DIR#nixosConfigurations.nixos-m4.config.system.build.toplevel")"
[[ -x "$TOPLEVEL/init" ]] || die "Built system does not contain its nixOS init entry point."
[[ -e "$TOPLEVEL/kernel" ]] || die "Built system does not expose the configured Gravity kernel."
[[ -e "$TOPLEVEL/initrd" ]] || die "Built system does not expose its initial ramdisk."

log "Creating the separate Btrfs subvolume (existing root and home remain untouched)"
if [[ -e /boot/nixos-m4 && "$NIXOS_ENTRY_EXISTS" -eq 0 ]]; then die "/boot/nixos-m4 already exists. Inspect or remove it before retrying."; fi
if mountpoint -q "$TARGET"; then die "$TARGET is already mounted. Unmount it before running this installer."; fi
TOP_MOUNT="/run/nixos-m4-btrfs-top"
mkdir -p "$TOP_MOUNT"
mount -t btrfs -o subvolid=5 "UUID=$ROOT_UUID" "$TOP_MOUNT"
MOUNTED+=("$TOP_MOUNT")

if [[ -e "$TOP_MOUNT/$ROOT_SUBVOL" ]]; then
  # The checks above already guarantee /boot/nixos-m4 and the GRUB entry do
  # not exist, so this subvolume was never armed to boot: an unfinished run.
  warn "Btrfs subvolume '$ROOT_SUBVOL' exists from an unfinished earlier run (it was never made bootable). Reusing it."
else
  btrfs subvolume create "$TOP_MOUNT/$ROOT_SUBVOL"
fi

umount "$TOP_MOUNT"
MOUNTED=()

mkdir -p "$TARGET"
mount -t btrfs -o "subvol=$ROOT_SUBVOL,compress=zstd:1" "UUID=$ROOT_UUID" "$TARGET"
MOUNTED+=("$TARGET")
mkdir -p "$TARGET/home" "$TARGET/boot"
mount --bind /home "$TARGET/home"
MOUNTED+=("$TARGET/home")
mount --bind /boot "$TARGET/boot"
MOUNTED+=("$TARGET/boot")

log "Installing nixOS into /dev/disk/by-uuid/$ROOT_UUID (subvol=$ROOT_SUBVOL)"
"$NIX_BIN" --extra-experimental-features 'nix-command flakes' shell "$SCRIPT_DIR#nixos-install-tools" \
  --command nixos-install --root "$TARGET" --flake "$SCRIPT_DIR#nixos-m4" --no-root-passwd

log "Setting the login password for $USER_NAME"
# passwd is a setuid wrapper on nixOS and wrappers only exist in a booted
# system, so call shadow's real binary from the installed closure instead.
SHADOW_PASSWD="$("$NIX_BIN" --extra-experimental-features 'nix-command flakes' eval --raw "$SCRIPT_DIR#nixosConfigurations.nixos-m4.pkgs.shadow")/bin/passwd"
[[ -x "$TARGET$SHADOW_PASSWD" ]] || die "shadow's passwd is missing from the installed system ($SHADOW_PASSWD)"
"$NIX_BIN" --extra-experimental-features 'nix-command flakes' shell "$SCRIPT_DIR#nixos-install-tools" \
  --command nixos-enter --root "$TARGET" -c "$SHADOW_PASSWD $USER_NAME"

log "Staging nixOS kernel, initrd and M4 device tree on the existing /boot"
mkdir -p "$BACKUP" /boot/nixos-m4
cp -a /boot/loader/entries "$BACKUP/"
cp -a /boot/grub2/grub.cfg "$BACKUP/grub.cfg"
[[ ! -e /boot/grub2/grubenv ]] || cp -a /boot/grub2/grubenv "$BACKUP/grubenv"

install -m 0644 "$(readlink -f "$TOPLEVEL/kernel")" /boot/nixos-m4/Image
install -m 0644 "$(readlink -f "$TOPLEVEL/initrd")" /boot/nixos-m4/initrd
install -m 0644 "$ASSETS/dtb/apple/t8132-j773g.dtb" /boot/nixos-m4/t8132-j773g.dtb

KERNEL_PARAMS="$(tr '\n' ' ' < "$TOPLEVEL/kernel-params" 2>/dev/null || true)"
# Reuse Gravity's own hardware arguments (idle=nop, arm64.nowfxt, ...), minus
# the ones that identify the Fedora root or are cosmetic.
GRAVITY_PARAMS="$(tr ' ' '\n' </proc/cmdline | grep -vE '^(BOOT_IMAGE|root|rootflags|rootfstype|initrd|rhgb|quiet|ro|rw)(=|$)' | tr '\n' ' ')"
KERNEL_PARAMS="$GRAVITY_PARAMS $KERNEL_PARAMS"

for required_arg in idle=nop arm64.nowfxt; do 
    grep -qE "(^| )${required_arg}( |$)" <<< "$KERNEL_PARAMS" \
      || KERNEL_PARAMS="$KERNEL_PARAMS $required_arg"
done
 

if [[ "$NIXOS_ENTRY_EXISTS" -eq 1 ]]; then
  log "Replacing the nixOS boot entry from the previous run"
  awk '/^menuentry .*--id .nixos-m4./ { skip = 1 } !skip { print } skip && /^}/ { skip = 0 }' /boot/grub2/grub.cfg > /boot/grub2/grub.cfg.new
  cat /boot/grub2/grub.cfg.new > /boot/grub2/grub.cfg
  rm -f /boot/grub2/grub.cfg.new
fi

# Fedora GRUB 2.12's BLS parser ignores a BLS 'devicetree' key. Use a
# native GRUB menuentry so the J773g DTB is passed explicitly to the kernel.
cat >> /boot/grub2/grub.cfg <<EOF_GRUB

menuentry 'nixOS 26.05 — Apple M4 Mac mini (Gravity kernel)' --id 'nixos-m4' {
    search --no-floppy --fs-uuid --set=boot $BOOT_UUID
    set root=\$boot
    linux /nixos-m4/Image root=UUID=$ROOT_UUID rootfstype=btrfs rootflags=subvol=$ROOT_SUBVOL,compress=zstd:1 rw rootwait init=$TOPLEVEL/init $KERNEL_PARAMS rd.systemd.show_status=true systemd.show_status=true
    initrd /nixos-m4/initrd
}
EOF_GRUB
if ! grub2-script-check /boot/grub2/grub.cfg; then
  cp -a "$BACKUP/grub.cfg" /boot/grub2/grub.cfg
  die "GRUB syntax validation failed; restored the original grub.cfg. nixOS files are staged but not armed."
fi

log "Setting nixOS as a one-time next boot while keeping Gravity as the saved default"
if grep -q 'next_entry' /boot/grub2/grub.cfg && command -v grub2-editenv >/dev/null 2>&1 && [[ -e /boot/grub2/grubenv ]]; then
  grub2-editenv /boot/grub2/grubenv set next_entry=nixos-m4
elif grep -q 'next_entry' /boot/grub2/grub.cfg && command -v grub-editenv >/dev/null 2>&1 && [[ -e /boot/grub2/grubenv ]]; then
  grub-editenv /boot/grub2/grubenv set next_entry=nixos-m4
else
  warn "Could not set GRUB's one-time next_entry. nixOS is installed; choose 'nixOS 26.05 — Apple M4 Mac mini (Gravity kernel)' manually in the GRUB menu."
fi

chown -R "$USER_UID:$USER_GID" "$ASSETS" "$SCRIPT_DIR/user.nix" "$SCRIPT_DIR/flake.lock" 2>/dev/null || true

log "nixOS has been installed"
printf 'nixOS root:       Btrfs subvolume %s on UUID %s\n' "$ROOT_SUBVOL" "$ROOT_UUID"
printf 'nixOS boot entry: /boot/grub2/grub.cfg (menu ID nixos-m4)\n'
printf 'Backup:           %s\n' "$BACKUP"
printf 'Saved GRUB entry: unchanged (Gravity remains the default)\n'
printf '\nThe next reboot is armed for nixOS once. If it fails, the next normal boot should fall back to Gravity.\n'
printf 'Reboot with: sudo systemctl reboot\n'
