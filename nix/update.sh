#!/usr/bin/env bash
# update.sh 
#
# Pulls the newest Gravity 16k kernel RPMs from the project's Fedora COPR repo,
# re-wraps them into the nixOS prebuilt-kernel assets, rebuilds the flake,
# restages /boot/nixos-m4 and the GRUB entry, and after a verified reboot
# uninstalls the old kernel by pruning old system generations.
#
# Subcommands:
#   check            Report current vs newest available kernel, change nothing.
#   update (default) Download -> extract -> patch flake -> build -> stage /boot -> arm GRUB.
#   verify           Run AFTER rebooting into the new kernel; confirms and un-stages the old boot files.
#   rollback         Restore the previous kernel/boot entry (kept in /boot/nixos-m4-prev).
#   cleanup          Old-kernel removal: prune old generations + garbage collect.
set -Eeuo pipefail

# sudo's secure_path does not necessarily contain the nixOS profile.
export PATH="/run/current-system/sw/bin:$PATH"

# -------------- constants --------------
REPO_DIR="${NIXOS_FLAKE_DIR:-/home/pax/Documents/dev/nix}"   # flake dir (contains flake.nix, configuration.nix, assets/)
STATE_DIR="${NIXOS_UPDATE_STATE:-/var/lib/nixos-m4-kernel-update}"
COPR_BASE="https://download.copr.fedorainfracloud.org/results/adevwithanidea/gravity/fedora-44-aarch64"
# COPR releasever pin; matches the fc tag in Gravity kernel releases.
FEDORA_RELEASEVER="44"

BOOT_DIR="/boot/nixos-m4"          # staged kernel files, referenced by the GRUB entry
BOOT_PREV="/boot/nixos-m4-prev"    # rollback copy of the previous staged kernel
GRUB_CFG="/boot/grub2/grub.cfg"
GRUB_ENV="/boot/grub2/grubenv"
ENTRY_ID="nixos-m4"
ENTRY_TITLE="nixOS 26.05 — Apple M4 Mac mini (Gravity kernel)"
WORK_DIR="$STATE_DIR/work"         # RPM downloads + extraction root (tmp)

log()  { printf '\n\033[1;36m==> %s\033[0m\n' "$*" | tee -a "$STATE_DIR/update.log"; }
warn() { printf '\033[1;33mWARNING: %s\033[0m\n' "$*" | tee -a "$STATE_DIR/update.log" >&2; }
die()  { printf '\033[1;31mERROR: %s\033[0m\n' "$*" | tee -a "$STATE_DIR/update.log" >&2; exit 1; }

mkdir -p "$STATE_DIR"
exec > >(tee -a "$STATE_DIR/update.log") 2>&1

NIX=(nix --extra-experimental-features "nix-command flakes")

# -------------- helpers --------------
need_root() {
    [[ ${EUID} -eq 0 ]] || die "Run as root: sudo bash update.sh $1"
    [[ -e /etc/NIXOS ]] || die "This script must run from the booted nixOS system, not Gravity."
}

# The updater must run while booted into nixOS.
check_booted_nixos() {
    [[ "$(uname -r)" == *.gravity.*+16k ]] || die "Running kernel '$(uname -r)' is not a Gravity 16k kernel."
    [[ -e /run/current-system ]] || die "/run/current-system missing, are you really booted into nixOS?"
    [[ -d "$REPO_DIR" && -f "$REPO_DIR/flake.nix" ]] || die "Flake dir not found at $REPO_DIR, set NIXOS_FLAKE_DIR."
    grep -q "gravity" <(tr '\0' ' ' </proc/cmdline) 2>/dev/null || true   # informational only
}

# Read ROOT_UUID / BOOT_UUID from filesystems.nix. 
read_disk_ids() {
    ROOT_UUID="$(grep -oP 'device = "/dev/disk/by-uuid/\K[0-9a-f-]+' "$REPO_DIR/filesystems.nix" | head -1)"
    BOOT_UUID="$(grep -oP 'device = "/dev/disk/by-uuid/\K[0-9a-f-]+' "$REPO_DIR/filesystems.nix" | tail -1)"
    [[ "$ROOT_UUID" =~ ^[0-9a-f-]{36}$ ]] || die "Could not read ROOT_UUID from filesystems.nix"
    [[ "$BOOT_UUID" =~ ^[0-9a-f-]{36}$ ]] || die "Could not read BOOT_UUID from filesystems.nix"
    grep -q 'subvol=nixos' "$REPO_DIR/filesystems.nix" || die "filesystems.nix does not use subvol=nixos; refusing to write a GRUB entry for an unknown root."
}

# Provision extraction tools from nixpkgs (cached after first use).
# rpm and kmod have extra outputs (man), so the tool is located by scanning
# every printed output for its bin directory.
get_tools() {
    log "Fetching tool store paths (rpm, cpio, kmod, grub2) from nixpkgs"
    local paths
    paths="$("${NIX[@]}" build nixpkgs#rpm nixpkgs#cpio nixpkgs#kmod nixpkgs#grub2 --no-link --print-out-paths)" \
        || die "nix build of tools failed (network? nym-vpnc connected?)"
    mapfile -t P <<< "$paths"
    find_tool() { # find_tool <binary> <store paths...>
        local b="$1" p
        shift
        for p in "$@"; do
            [[ -x "$p/bin/$b" ]] && { printf '%s/bin\n' "$p"; return 0; }
        done
        return 1
    }
    RPM_BIN="$(find_tool rpm2cpio "${P[@]}")"          || die "rpm2cpio not found in nixpkgs#rpm outputs"
    CPIO_BIN="$(find_tool cpio "${P[@]}")"             || die "cpio not found in nixpkgs#cpio outputs"
    KMOD_BIN="$(find_tool depmod "${P[@]}")"           || die "depmod not found in nixpkgs#kmod outputs"
    GRUB_BIN="$(find_tool grub-script-check "${P[@]}")" || die "grub-script-check not found in nixpkgs#grub2 outputs"
    for b in "$RPM_BIN/rpm2cpio" "$CPIO_BIN/cpio" "$KMOD_BIN/depmod" "$GRUB_BIN/grub-script-check" "$GRUB_BIN/grub-editenv"; do
        [[ -x "$b" ]] || die "Expected tool missing: $b"
    done
}

# Query the COPR repo metadata; find the newest kernel NVR and the payload RPM URLs.
# Sets: LATEST_NVR, LATEST_VER, LATEST_REL, RPM_URLS (array: core + every modules subpackage).
query_copr() {
    log "Querying COPR repo metadata: $COPR_BASE"
    curl -fsSL --retry 3 --connect-timeout 30 "$COPR_BASE/repodata/repomd.xml" -o "$WORK_DIR/repomd.xml" \
        || die "Cannot reach COPR. Check network (nym-vpnc status), nym blocks all traffic when logged out."
    local out
    out="$(python3 - "$WORK_DIR/repomd.xml" "$COPR_BASE" <<'PYEOF'
import gzip
import re
import sys
import urllib.request
import xml.etree.ElementTree as ET

repomd_path, base = sys.argv[1], sys.argv[2]
NSR = {"r": "http://linux.duke.edu/metadata/repo"}
root = ET.parse(repomd_path).getroot()
primary = None
for d in root.findall("r:data", NSR):
    if d.get("type") == "primary":
        primary = d.find("r:location", NSR).get("href")
if not primary:
    sys.exit("primary metadata not found in repomd.xml")

req = urllib.request.Request(f"{base}/{primary}", headers={"User-Agent": "curl/8.0"})
blob = urllib.request.urlopen(req, timeout=180).read()
if primary.endswith(".gz") or blob[:2] == b"\x1f\x8b":
    blob = gzip.decompress(blob)

NSC = {"c": "http://linux.duke.edu/metadata/common"}
proot = ET.fromstring(blob)
pkgs = []
for pkg in proot.findall("c:package", NSC):
    name = pkg.find("c:name", NSC).text
    v = pkg.find("c:version", NSC)
    href = pkg.find("c:location", NSC).get("href")
    pkgs.append((name, v.get("rel"), href))

def relnum(rel):
    m = re.match(r"(\d+)\.", rel or "")
    return int(m.group(1)) if m else -1

core = [p for p in pkgs if p[0] == "kernel-16k-core"]
if not core:
    sys.exit("no kernel-16k-core in repo metadata")
core.sort(key=lambda p: (relnum(p[1]), p[1]))
_, rel, href_core = core[-1]

fname = href_core.rsplit("/", 1)[-1]                       # kernel-16k-core-7.3.0-544.gravity.fc44.aarch64.rpm
nvr = fname[:-len(".aarch64.rpm")][len("kernel-16k-core-"):]  # 7.3.0-544.gravity.fc44

urls = [href_core]
# Fedora >= 43 splits the module tree: modules-core (essential) + modules + extra (+ internal).
# The module index in the RPM payload is absent either way; all of them must be extracted.
mod_pkgs = sorted((p for p in pkgs if p[0].startswith("kernel-16k-modules") and p[1] == rel),
                  key=lambda p: p[0])
if not mod_pkgs:
    sys.exit(f"no kernel-16k-modules* packages for {rel} in repo metadata")
names = {p[0] for p in mod_pkgs}
if "kernel-16k-modules-core" not in names and "kernel-16k-modules" not in names:
    sys.exit(f"repo has neither modules nor modules-core for {rel}; the module set would be incomplete")
for _, _, href in mod_pkgs:
    urls.append(href)
print(nvr)
print("\n".join(urls))
PYEOF
)" || die "COPR metadata parse failed."
    LATEST_NVR="$(sed -n 1p <<< "$out")"
    mapfile -t RPM_URLS <<< "$(sed -n '2,$p' <<< "$out" | sed "s|^|$COPR_BASE/|")"
    LATEST_VER="${LATEST_NVR%-*}"; LATEST_REL="${LATEST_NVR##*-}"
    log "Newest kernel in COPR: $LATEST_NVR (running: $(uname -r))"
    log "Payload RPMs: ${#RPM_URLS[@]}"
}

# Unpacked kernel release string, e.g. 7.3.0-544.gravity.fc44.aarch64+16k
nvr_to_kver() { printf '%s.aarch64+16k\n' "$1"; }

# Download an RPM, resuming partial files and reusing complete ones.
fetch_rpm() {
    local url="$1" out="$2"
    if [[ -s "$out" ]] && [[ "$(head -c 4 "$out" | od -An -tx1 | tr -d ' \n')" == "edabeedb" ]]; then
        log "Reusing existing download: $out"
        return 0
    fi
    curl -fsSL --retry 3 -C - "$url" -o "$out" || die "download failed: $out"
}

# -------------- check subcommand --------------
cmd_check() {
    need_root check; check_booted_nixos
    mkdir -p "$WORK_DIR"
    query_copr
    echo
    echo "Current kernel : $(uname -r)"
    echo "Latest in COPR : $(nvr_to_kver "$LATEST_NVR")"
    local u
    for u in "${RPM_URLS[@]}"; do echo "RPM            : $u"; done
    if [[ "$(uname -r)" == "$(nvr_to_kver "$LATEST_NVR")" ]]; then
        echo "Already up to date."
    else
        echo "Update available. Run: sudo bash update.sh update"
    fi
}

# -------------- update subcommand --------------
cmd_update() {
    need_root update; check_booted_nixos; read_disk_ids

    if [[ -f "$STATE_DIR/pending-kver" ]]; then
        die "An update to $(cat "$STATE_DIR/pending-kver") was staged but never verified. Reboot, then run: sudo bash update.sh verify (or: sudo bash update.sh rollback)"
    fi

    local CURRENT_KVER="$(uname -r)"
    local CURRENT_NVR="${CURRENT_KVER%.aarch64+16k}"
    [[ -d "$ASSETS_DIR" ]] || die "$ASSETS_DIR missing, this machine was not installed with the expected layout."
    # The repo belongs to a regular user; files written below are handed back.
    local REPO_USER REPO_HOME
    REPO_USER="$(stat -c %U "$REPO_DIR")"
    REPO_HOME="$(getent passwd "$REPO_USER" | cut -d: -f6)"

    # 1. network + tools + latest kernel
    mkdir -p "$WORK_DIR"
    get_tools
    query_copr
    local NEW_KVER; NEW_KVER="$(nvr_to_kver "$LATEST_NVR")"
    if [[ "$CURRENT_KVER" == "$NEW_KVER" && "${FORCE_UPDATE:-0}" != "1" ]]; then
        log "Already running the newest kernel ($CURRENT_KVER). Nothing to do."
        return 0
    fi
    if [[ "$CURRENT_KVER" > "$NEW_KVER" && "${FORCE_UPDATE:-0}" != "1" ]]; then
        warn "Running kernel is NEWER than COPR latest (downgrade?). Aborting."; return 1
    fi

    # 2. download the payload RPMs (core + every kernel-16k-modules* subpackage)
    log "Downloading kernel RPMs"
    local url i=0
    rm -f "$WORK_DIR"/rpm-*.rpm
    for url in "${RPM_URLS[@]}"; do
        i=$((i+1))
        fetch_rpm "$url" "$WORK_DIR/rpm-$i.rpm"
    done
    for f in "$WORK_DIR"/rpm-*.rpm; do
        # RPM payload magic: 0xED 0xAB 0xEE 0xDB
        [[ "$(head -c 4 "$f" | od -An -tx1 | tr -d ' \n')" == "edabeedb" ]] || die "Not a valid RPM: $f"
    done

    # 3. extract (cpio payload, paths are relative: ./lib/modules/<kver>/...)
    local EXTRACT_ROOT="$WORK_DIR/root"
    rm -rf "$EXTRACT_ROOT"; mkdir -p "$EXTRACT_ROOT"
    ( cd "$EXTRACT_ROOT"
      for r in "$WORK_DIR"/rpm-*.rpm; do
          "$RPM_BIN/rpm2cpio" "$r" | "$CPIO_BIN/cpio" -idm --quiet \
              || die "extraction failed for $r"
      done ) || die "RPM extraction failed"
    local NEWKVER_DIR="$EXTRACT_ROOT/lib/modules/$NEW_KVER"
    [[ -d "$NEWKVER_DIR" ]] || die "Extracted tree has no lib/modules/$NEW_KVER"
    [[ -s "$NEWKVER_DIR/vmlinuz" ]] || die "vmlinuz missing in extracted tree"
    [[ "$(od -An -N2 -t x1 "$NEWKVER_DIR/vmlinuz" | tr -d ' \n')" == "4d5a" ]] \
        || die "Extracted vmlinuz lacks the EFI PE (MZ) header of a zboot kernel"
    [[ -s "$NEWKVER_DIR/config" ]] || die "kernel config missing in extracted tree"
    [[ -s "$NEWKVER_DIR/dtb/apple/t8132-j773g.dtb" ]] || die "J773g device tree missing in extracted tree"

    # Mandatory built-in options 
    for opt in ARM64_16K_PAGES BLK_DEV_INITRD DEVTMPFS DEVTMPFS_MOUNT EFI EFI_STUB EFI_ZBOOT OF \
               KERNEL_ZSTD NVME_CORE BLK_DEV_NVME NVME_APPLE APPLE_MAILBOX APPLE_SART BTRFS_FS EXT4_FS RD_ZSTD; do
        grep -qx "CONFIG_${opt}=y" "$NEWKVER_DIR/config" \
            || die "New kernel lacks built-in CONFIG_${opt}, cannot boot this root. Aborting (nothing was changed)."
    done

    # 4. generate module index files (depmod),  RPM payload does not carry them
    log "Generating module dependency index (depmod)"
    "$KMOD_BIN/depmod" -b "$EXTRACT_ROOT" "$NEW_KVER" || die "depmod failed"
    [[ -s "$NEWKVER_DIR/modules.dep" ]] || die "depmod produced no modules.dep"
    # The initrd module closure copies modules.order as a depmod ordering hint,
    # this COPR payload does not ship it, so generate it from the module tree.
    if [[ ! -s "$NEWKVER_DIR/modules.order" ]]; then
        log "Generating modules.order (not shipped in this kernel payload)"
        ( cd "$NEWKVER_DIR" && find kernel -type f -name '*.ko*' | sort > modules.order )
    fi
    [[ -s "$NEWKVER_DIR/modules.order" ]] || die "modules.order generation failed"

    # 5. replace the flake assets
    log "Replacing assets in $ASSETS_DIR (firmware kept as-is)"
    install -m 0644 "$NEWKVER_DIR/vmlinuz" "$ASSETS_DIR/vmlinuz"
    install -m 0644 "$NEWKVER_DIR/config" "$ASSETS_DIR/kernel.config"
    mkdir -p "$ASSETS_DIR/dtb/apple"
    install -m 0644 "$NEWKVER_DIR/dtb/apple/t8132-j773g.dtb" "$ASSETS_DIR/dtb/apple/t8132-j773g.dtb"
    rm -rf "$ASSETS_DIR/modules"
    mkdir -p "$ASSETS_DIR/modules"
    cp -a "$NEWKVER_DIR/." "$ASSETS_DIR/modules/"
    rm -rf "$ASSETS_DIR/modules/build" "$ASSETS_DIR/modules/source"
    [[ -s "$ASSETS_DIR/modules/modules.dep" ]] || die "module index missing in assets"
    [[ -s "$ASSETS_DIR/firmware/vendor/.vendorfw.manifest" ]] || die "vendor firmware manifest missing in assets — do not delete assets/firmware"

    # 6. patch configuration.nix
    log "Patching configuration.nix: $CURRENT_KVER -> $NEW_KVER"
    local CFG="$REPO_DIR/configuration.nix"
    esc() { printf '%s' "$1" | sed 's/[.[\*^$/]/\\&/g'; }
    # The configured release matches either the running kernel (first attempt)
    # or the target release (retry after an earlier failed build), anything
    # else needs a fix :D.
    local CONFIGURED_KVER
    CONFIGURED_KVER="$(grep -oP 'kernelRelease = "\K[^"]+' "$CFG" || true)"
    if [[ "$CONFIGURED_KVER" == "$CURRENT_KVER" ]]; then
        sed -i "s/kernelRelease = \"$(esc "$CURRENT_KVER")\";/kernelRelease = \"$(esc "$NEW_KVER")\";/" "$CFG"
    elif [[ "$CONFIGURED_KVER" != "$NEW_KVER" ]]; then
        die "configuration.nix kernelRelease ($CONFIGURED_KVER) matches neither the running kernel ($CURRENT_KVER) nor the target ($NEW_KVER),  manual review needed"
    fi
    grep -qF "kernelRelease = \"$NEW_KVER\";" "$CFG" || die "kernelRelease patch did not apply"
    # kernelBase version only changes when the upstream Linux version bumps 
    local CUR_VER="${CURRENT_NVR%-*}"
    sed -i "s/version = \"$(esc "$CUR_VER")\";/version = \"$(esc "$LATEST_VER")\";/" "$CFG" || true
    chown -R "$(stat -c %u "$REPO_DIR"):$(stat -c %g "$REPO_DIR")" \
        "$ASSETS_DIR/vmlinuz" "$ASSETS_DIR/kernel.config" "$ASSETS_DIR/dtb" "$ASSETS_DIR/modules" "$CFG"

    # 7. make the flake see the new assets
    # Staging is enough for nix, the commit happens after the switch (step 9b)
    # so failed builds and test runs never leave kernel commits in the log.
    if git -C "$REPO_DIR" rev-parse --show-toplevel >/dev/null 2>&1; then
        # git runs as the repo owner: root in a user-owned repo trips git's
        # ownership check, and the commit should carry the owner's identity.
        sudo -u "$REPO_USER" env HOME="$REPO_HOME" git -C "$REPO_DIR" add assets configuration.nix \
            || warn "git add failed, nix may build with stale assets; check before rebooting"
    else
        warn "Repo has no .git, nix will still copy plain directories, but verify the build picked up the new assets."
    fi

    # 8. build the new system closure
    log "Building nixOS toplevel (this reuses the prebuilt kernel; no kernel compilation)"
    local TOPLEVEL
    TOPLEVEL="$("${NIX[@]}" build "$REPO_DIR#nixosConfigurations.nixos-m4.config.system.build.toplevel" --no-link --print-out-paths | tail -1)" \
        || die "toplevel build failed"
    [[ -x "$TOPLEVEL/init" && -e "$TOPLEVEL/kernel" && -e "$TOPLEVEL/initrd" && -s "$TOPLEVEL/kernel-params" ]] \
        || die "Built toplevel is incomplete (missing kernel/initrd/kernel-params)"
    # The staged kernel must be byte-identical to the new vmlinuz, a mismatch
    # means the build used stale assets.
    [[ "$(sha256sum < "$(readlink -f "$TOPLEVEL/kernel")" | awk '{print $1}')" == "$(sha256sum < "$ASSETS_DIR/vmlinuz" | awk '{print $1}')" ]] \
        || die "Built kernel does not match assets/vmlinuz, the build used stale assets."
    log "Built: $TOPLEVEL"

    # 9. activate the new userspace now (running kernel stays old — that is fine)
    local OLD_TOPLEVEL
    OLD_TOPLEVEL="$(readlink -f /run/current-system)"   # captured before the switch, it is the rollback target
    [[ -e "$OLD_TOPLEVEL/init" ]] || die "Current toplevel $OLD_TOPLEVEL/init missing; cannot record rollback target."
    log "Switching into the new generation"
    # switch-to-configuration exits with the count of units that failed to
    # (re)start; units already failing before the switch keep failing, so only
    # brand-new failures are fatal.
    local PRE_FAILED POST_FAILED NEWLY_FAILED
    PRE_FAILED="$(systemctl list-units --failed --no-legend --plain | awk '{print $1}' | sort)"
    if ! nixos-rebuild switch --flake "$REPO_DIR#nixos-m4"; then
        POST_FAILED="$(systemctl list-units --failed --no-legend --plain | awk '{print $1}' | sort)"
        NEWLY_FAILED="$(comm -13 <(printf '%s\n' "$PRE_FAILED") <(printf '%s\n' "$POST_FAILED") | tr '\n' ' ')"
        if [[ -n "${NEWLY_FAILED// /}" ]]; then
            die "nixos-rebuild switch failed with new failing units: $NEWLY_FAILED"
        fi
        warn "switch exited non-zero, but the failed units are unchanged pre-existing ones; continuing"
    fi

    # 9b. record the update in git now that it actually happened; scoped to
    # the paths the updater touches, so a re-run with identical assets is a no-op.
    if git -C "$REPO_DIR" rev-parse --show-toplevel >/dev/null 2>&1; then
        sudo -u "$REPO_USER" env HOME="$REPO_HOME" git -C "$REPO_DIR" commit -m \
            "$(if [[ "$CURRENT_NVR" == "$LATEST_NVR" ]]; then
                   printf 'nix: kernel %s (auto, refresh assets)' "$LATEST_NVR"
               else
                   printf 'nix: kernel %s -> %s (auto)' "$CURRENT_NVR" "$LATEST_NVR"
               fi)" \
            -- assets configuration.nix \
            || log "git: assets/configuration unchanged — no commit needed"
    fi

    # 10. stage /boot (keep the previous set for rollback)
    local BOOT_FREE_KIB
    BOOT_FREE_KIB="$(df -Pk /boot | awk 'NR==2{print $4}')"
    [[ "$BOOT_FREE_KIB" -ge 500000 ]] || die "/boot has only $((BOOT_FREE_KIB/1024)) MiB free; need ~500 MiB to stage + keep a rollback copy."
    rm -rf "$BOOT_PREV"; mkdir -p "$BOOT_PREV"
    cp -a "$BOOT_DIR/Image" "$BOOT_DIR/initrd" "$BOOT_DIR/t8132-j773g.dtb" "$BOOT_PREV/" 2>/dev/null \
        || die "Could not back up current $BOOT_DIR files"
    {
        echo "# Rollback data for kernel update $(date -u +%Y-%m-%dT%H:%M:%SZ)"
        echo "prev_kernel_release=$CURRENT_KVER"
        echo "prev_toplevel=$OLD_TOPLEVEL"
    } > "$BOOT_PREV/ROLLBACK.txt"

    log "Staging new kernel, initrd and DTB into $BOOT_DIR"
    install -m 0644 "$(readlink -f "$TOPLEVEL/kernel")" "$BOOT_DIR/Image"
    install -m 0644 "$(readlink -f "$TOPLEVEL/initrd")" "$BOOT_DIR/initrd"
    install -m 0644 "$ASSETS_DIR/dtb/apple/t8132-j773g.dtb" "$BOOT_DIR/t8132-j773g.dtb"

    # 11. rewrite the GRUB entry (same as the original installer)
    log "Rewriting GRUB menu entry '$ENTRY_ID'"
    cp -a "$GRUB_CFG" "$STATE_DIR/grub.cfg.pre-update"
    awk '/^menuentry .*--id .'"$ENTRY_ID".'/ { skip = 1 } !skip { print } skip && /^}/ { skip = 0 }' \
        "$GRUB_CFG" > "$GRUB_CFG.new"
    # kernel params: reuse the current boot's Gravity args, add the new generation's params, dedupe
    local GRAVITY_PARAMS KERNEL_PARAMS
    GRAVITY_PARAMS="$(tr ' ' '\n' </proc/cmdline | grep -vE '^(BOOT_IMAGE|root|rootflags|rootfstype|init|initrd|rhgb|quiet|ro|rw)(=|$)' | tr '\n' ' ')"
    KERNEL_PARAMS="$(printf '%s %s' "$GRAVITY_PARAMS" "$(tr '\n' ' ' < "$TOPLEVEL/kernel-params" 2>/dev/null || true)" \
        | tr ' ' '\n' | awk 'NF && !seen[$0]++' | tr '\n' ' ')"
    for required_arg in idle=nop arm64.nowfxt; do
        grep -qE "(^| )${required_arg}( |$)" <<< "$KERNEL_PARAMS" || KERNEL_PARAMS="$KERNEL_PARAMS $required_arg"
    done
    cat >> "$GRUB_CFG.new" <<EOF_GRUB

menuentry '$ENTRY_TITLE' --id '$ENTRY_ID' {
    search --no-floppy --fs-uuid --set=boot $BOOT_UUID
    set root=\$boot
    linux /nixos-m4/Image root=UUID=$ROOT_UUID rootfstype=btrfs rootflags=subvol=nixos,compress=zstd:1 rw rootwait init=$TOPLEVEL/init $KERNEL_PARAMS rd.systemd.show_status=true systemd.show_status=true
    initrd /nixos-m4/initrd
}
EOF_GRUB
    "$GRUB_BIN/grub-script-check" "$GRUB_CFG.new" || die "New grub.cfg failed syntax check (original left untouched)"
    cat "$GRUB_CFG.new" > "$GRUB_CFG"; rm -f "$GRUB_CFG.new"

    # 12. arm a one-time boot into nixOS (Gravity stays the saved default)
    if [[ -e "$GRUB_ENV" ]]; then
        "$GRUB_BIN/grub-editenv" "$GRUB_ENV" set next_entry="$ENTRY_ID" \
            || warn "Could not set next_entry, pick the nixOS entry manually with grub2-editenv /boot/grub2/grubenv set next_entry=nixos-m4."
    else
        warn "$GRUB_ENV not found, pick the nixOS entry manually: grub2-editenv /boot/grub2/grubenv set next_entry=nixos-m4."
    fi

    # 13. record state for post-reboot verification
    printf '%s\n' "$NEW_KVER" > "$STATE_DIR/pending-kver"
    printf '%s\n' "$CURRENT_KVER" > "$STATE_DIR/prev-kver"
    printf '%s\n' "$TOPLEVEL" > "$STATE_DIR/new-toplevel"
    ls /dev/dri/renderD* 2>/dev/null | wc -l > "$STATE_DIR/pre-rendernodes" || echo 0 > "$STATE_DIR/pre-rendernodes"
    rm -rf "$WORK_DIR"

    log "UPDATE STAGED. Kernel $CURRENT_KVER -> $NEW_KVER"
    echo
    echo "Next steps:"
    echo "  1. sudo systemctl reboot (one-time boot into nixOS is armed)"
    echo "  2. after reboot: sudo bash update.sh verify"
    echo "  3. if boot fails, the machine falls back to Gravity; boot nixOS via the GRUB menu,"
    echo "     then run: sudo bash update.sh rollback"
}

# -------------- verify subcommands --------------
cmd_verify() {
    need_root verify
    [[ -f "$STATE_DIR/pending-kver" ]] || die "No pending update recorded, run update.sh update first."
    local EXPECTED EXPECTED_NVR STAGED_TOPLEVEL
    EXPECTED="$(cat "$STATE_DIR/pending-kver")"
    STAGED_TOPLEVEL="$(cat "$STATE_DIR/new-toplevel")"
    if [[ "$(uname -r)" != "$EXPECTED" ]]; then
        die "Running kernel is $(uname -r), expected $EXPECTED. If the old kernel booted, run: sudo bash update.sh rollback"
    fi
    log "Running kernel matches staged update: $(uname -r)"

    if [[ ! -e "$STAGED_TOPLEVEL/init" ]]; then
        warn "Staged toplevel $STAGED_TOPLEVEL is gone from the store, do NOT run cleanup, report this."
    fi

    local FAILED
    FAILED="$(systemctl --failed --no-legend | wc -l)"
    [[ "$FAILED" -eq 0 ]] || warn "systemctl reports $FAILED failed unit(s): $(systemctl --failed --no-legend | head -5)"
    local RN
    RN="$(ls /dev/dri/renderD* 2>/dev/null | wc -l || true)"
    log "GPU render nodes: $RN (before update: $(cat "$STATE_DIR/pre-rendernodes" 2>/dev/null || echo '?'))"

    log "Removing rollback boot copy $BOOT_PREV"
    rm -rf "$BOOT_PREV"
    printf '%s\n' "$EXPECTED" > "$STATE_DIR/last-kver"
    rm -f "$STATE_DIR/pending-kver"
    log "Verification ok, new kernel is active. Old boot files removed. Old kernel remains in old generations until cleanup."
}

# -------------- rollback subcommand --------------
cmd_rollback() {
    need_root rollback
    [[ -d "$BOOT_PREV" ]] || die "No rollback copy at $BOOT_PREV (nothing to roll back, or verify already cleaned it)."
    local PREV_KVER PREV_TOPLEVEL
    PREV_KVER="$(grep -oP '(?<=^prev_kernel_release=).*' "$BOOT_PREV/ROLLBACK.txt")"
    PREV_TOPLEVEL="$(grep -oP '(?<=^prev_toplevel=).*' "$BOOT_PREV/ROLLBACK.txt")"
    read_disk_ids
    [[ -e "$PREV_TOPLEVEL/init" ]] || die "Previous toplevel $PREV_TOPLEVEL no longer exists in the store, cannot boot-rollback. Rebuild the previous generation instead."

    log "Restoring previous boot files (kernel $PREV_KVER)"
    install -m 0644 "$BOOT_PREV/Image" "$BOOT_DIR/Image"
    install -m 0644 "$BOOT_PREV/initrd" "$BOOT_DIR/initrd"
    install -m 0644 "$BOOT_PREV/t8132-j773g.dtb" "$BOOT_DIR/t8132-j773g.dtb"

    log "Rewriting GRUB entry to the previous toplevel"
    cp -a "$GRUB_CFG" "$STATE_DIR/grub.cfg.pre-rollback"
    awk '/^menuentry .*--id .'"$ENTRY_ID".'/ { skip = 1 } !skip { print } skip && /^}/ { skip = 0 }' \
        "$GRUB_CFG" > "$GRUB_CFG.new"
    local KERNEL_PARAMS
    KERNEL_PARAMS="$(tr ' ' '\n' </proc/cmdline | grep -vE '^(BOOT_IMAGE|root|rootflags|rootfstype|init|initrd|rhgb|quiet|ro|rw)(=|$)' | tr '\n' ' ')"
    for required_arg in idle=nop arm64.nowfxt; do
        grep -qE "(^| )${required_arg}( |$)" <<< "$KERNEL_PARAMS" || KERNEL_PARAMS="$KERNEL_PARAMS $required_arg"
    done
    cat >> "$GRUB_CFG.new" <<EOF_GRUB

menuentry '$ENTRY_TITLE' --id '$ENTRY_ID' {
    search --no-floppy --fs-uuid --set=boot $BOOT_UUID
    set root=\$boot
    linux /nixos-m4/Image root=UUID=$ROOT_UUID rootfstype=btrfs rootflags=subvol=nixos,compress=zstd:1 rw rootwait init=$PREV_TOPLEVEL/init $KERNEL_PARAMS rd.systemd.show_status=true systemd.show_status=true
    initrd /nixos-m4/initrd
}
EOF_GRUB
    get_tools || true
    "$GRUB_BIN/grub-script-check" "$GRUB_CFG.new" || die "grub syntax check failed; original untouched"
    cat "$GRUB_CFG.new" > "$GRUB_CFG"; rm -f "$GRUB_CFG.new"
    "$GRUB_BIN/grub-editenv" "$GRUB_ENV" set next_entry="$ENTRY_ID" || warn "Could not arm one-time boot; select manually."
    rm -f "$STATE_DIR/pending-kver"
    log "Rollback staged, reboot now (sudo systemctl reboot), then the old kernel $PREV_KVER boots."
    warn "configuration.nix still references the newer kernel, run update.sh again later, or git -C $REPO_DIR revert the auto kernel commit."
}

# -------------- cleanup subcommand --------------
cmd_cleanup() {
    need_root cleanup
    [[ -f "$STATE_DIR/pending-kver" ]] && die "Update pending verification — run verify (or rollback) before cleanup."
    local LAST
    LAST="$(cat "$STATE_DIR/last-kver" 2>/dev/null || uname -r)"
    log "Cleaning old kernel artifacts (keeping current: $LAST)"
    # Keep the newest 3 system generations (current + two rollback candidates),
    # then garbage-collect everything 
    nix-env -p /nix/var/nix/profiles/system --delete-generations +3 || warn "generation pruning failed"
    nix-collect-garbage -d || warn "garbage collection failed"
    rm -rf "$WORK_DIR" "$BOOT_PREV"
    log "Cleanup ok, old kernel store paths outside the kept generations are uninstalled."
}

# -------------- main --------------
ASSETS_DIR="$REPO_DIR/assets"
case "${1:-update}" in
    check)    cmd_check ;;
    update)   cmd_update ;;
    verify)   cmd_verify ;;
    rollback) cmd_rollback ;;
    cleanup)  cmd_cleanup ;;
    *) echo "Usage: sudo bash update.sh {check|update|verify|rollback|cleanup}" >&2; exit 2 ;;
esac
