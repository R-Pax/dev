{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.hardware.gravity.firmware;
in
{
  options.hardware.gravity.firmware = {
    loadFromEsp =
      lib.mkEnableOption "loading the vendor firmware the installer put in the ESP's vendorfw/firmware.cpio"
      // {
        default = config.hardware.gravity.enable;
        defaultText = lib.literalExpression "config.hardware.gravity.enable";
      };

    update = {
      enable =
        lib.mkEnableOption "regenerating the ESP's vendorfw from gravity/all_firmware.tar.gz whenever gravity-firmware changes"
        // {
          default = cfg.loadFromEsp;
          defaultText = lib.literalExpression "config.hardware.gravity.firmware.loadFromEsp";
        };

      fetchFromApple = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = ''
          Whether gravity-fwupdate may download firmware and audio tunings
          from Apple's servers that the installer's tarball lacks, as
          Gravity does by default.
        '';
      };
    };
  };

  config = lib.mkMerge [
    (lib.mkIf cfg.update.enable {
      systemd.services.gravity-fwupdate =
        let
          inherit (config.hardware.gravity.packages) gravity-firmware;
          stamp = "/var/lib/gravity-fwupdate/${baseNameOf gravity-firmware}";
        in
        {
          description = "Regenerate the ESP's vendor firmware";
          wantedBy = [ "multi-user.target" ];
          wants = lib.optional cfg.update.fetchFromApple "network-online.target";
          after = lib.optional cfg.update.fetchFromApple "network-online.target";
          unitConfig.ConditionPathExists = [
            "!${stamp}"
            "/proc/device-tree/chosen/gravity,efi-system-partition"
          ];
          environment.GRAVITY_FETCH_APPLE = if cfg.update.fetchFromApple then "1" else "0";
          serviceConfig = {
            Type = "oneshot";
            StateDirectory = "gravity-fwupdate";
            ExecStart = lib.getExe' gravity-firmware "gravity-fwupdate";
            ExecStartPost = "${lib.getExe' pkgs.coreutils "touch"} ${stamp}";
          };
        };
    })

    (lib.mkIf cfg.loadFromEsp {
      boot.initrd = {
        availableKernelModules = [
          "vfat"
          "nls_cp437"
          "nls_iso8859-1"
        ];

        systemd = {
          extraBin.cpio = lib.getExe pkgs.cpio;

          mounts = [
            {
              what = "vendorfw";
              where = "/sysroot/lib/firmware/vendor";
              type = "tmpfs";
              options = "mode=0755";
              unitConfig.ConditionPathExists = "/vendorfw";
              after = [ "gravity-firmware.service" ];
              wantedBy = [ "initrd-fs.target" ];
            }
          ];

          # dracut-gravity's load-gravity-firmware.sh.
          services.gravity-firmware = {
            description = "Load vendor firmware from the ESP";
            before = [
              "systemd-udevd.service"
              "systemd-udev-trigger.service"
              "sysinit.target"
              "shutdown.target"
            ];
            conflicts = [ "shutdown.target" ];
            wantedBy = [ "sysinit.target" ];
            unitConfig = {
              DefaultDependencies = false;
              ConditionPathExists = [
                "!/vendorfw"
                "/proc/device-tree/chosen/gravity,efi-system-partition"
              ];
            };
            serviceConfig = {
              Type = "oneshot";
              RemainAfterExit = true;
            };
            script = ''
              modprobe -a apple-mailbox nvme-apple vfat || true

              esp="$(tr -d '\000' < /proc/device-tree/chosen/gravity,efi-system-partition)"
              mkdir -p /run/.system-efi
              mounted=
              for i in $(seq 0 50); do
                if mount -t vfat -o ro "PARTUUID=$esp" /run/.system-efi 2>/dev/null; then
                  mounted=1
                  break
                fi
                sleep 0.1
              done
              if [ -z "$mounted" ]; then
                echo "Timed out mounting the ESP (PARTUUID=$esp)" >&2
                exit 1
              fi

              fw=/run/.system-efi/vendorfw/firmware.cpio
              if [ ! -e "$fw" ]; then
                echo "$fw is missing" >&2
                umount /run/.system-efi
                exit 1
              fi
              (cd / && cpio --quiet -i < "$fw")
              umount /run/.system-efi
              echo -n /vendorfw > /sys/module/firmware_class/parameters/path
            '';
          };

          # dracut-gravity's install-gravity-firmware.sh.
          services.gravity-firmware-install = {
            description = "Copy vendor firmware into the root file system";
            wantedBy = [ "initrd.target" ];
            before = [ "initrd.target" ];
            unitConfig = {
              ConditionPathExists = "/vendorfw";
              RequiresMountsFor = "/sysroot/lib/firmware/vendor";
            };
            serviceConfig = {
              Type = "oneshot";
              RemainAfterExit = true;
            };
            script = "cp -a /vendorfw/. /sysroot/lib/firmware/vendor";
          };
        };
      };
    })
  ];
}
