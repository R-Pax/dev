{ pkgs, ... }:

{
  imports = [
    ./link.nix
  ];

  home.username = "pax";
  home.homeDirectory = "/home/pax";
  home.stateVersion = "26.05";

  # GTK configuration
  gtk.enable = true;

  # Custom Xcursor theme
  home.pointerCursor = {
    enable = true;

    name = "macOS";
    size = 32;

    gtk.enable = true;

    package = pkgs.runCommand "macos-cursor-theme" {} ''
      mkdir -p $out/share/icons/macOS

      cp -r ${./cursors/macOS/xcursor}/. \
        $out/share/icons/macOS/

      chmod -R u+w $out/share/icons/macOS
      sed -i '/^Inherits=/d' $out/share/icons/macOS/index.theme
    '';
  };

  # Start graphical-session.target with the user manager instead and wait for its Wayland socket.
  systemd.user.services.quickshell = {
    Unit = {
      Description = "Quickshell pond-clock clock and media widget";
      StartLimitIntervalSec = "0";
    };

    Service = {
      Type = "simple";
      ExecStart = pkgs.writeShellScript "quickshell-pond-clock" ''
        export XDG_RUNTIME_DIR="''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
        export DBUS_SESSION_BUS_ADDRESS="''${DBUS_SESSION_BUS_ADDRESS:-unix:path=$XDG_RUNTIME_DIR/bus}"

        while true; do
          if [[ -n "''${WAYLAND_DISPLAY:-}" && -S "$XDG_RUNTIME_DIR/$WAYLAND_DISPLAY" ]]; then
            break
          fi

          for socket in "$XDG_RUNTIME_DIR"/wayland-*; do
            if [[ -S "$socket" ]]; then
              export WAYLAND_DISPLAY="''${socket##*/}"
              break 2
            fi
          done

          sleep 1
        done

        exec ${pkgs.quickshell}/bin/quickshell --config pond-clock --no-duplicate
      '';
      Restart = "on-failure";
      RestartSec = "2s";
    };

    Install.WantedBy = [ "default.target" ];
  };
}

