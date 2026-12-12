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
}

