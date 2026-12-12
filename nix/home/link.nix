{ lib, ... }:

{
  home.file.".zshrc".source = ./conf/zsh/.zshrc;
  xdg.configFile = {
    "ghostty/config.ghostty" = {
      source = ./conf/ghostty/config.ghostty;
      force = true;
    };

    "tmux/tmux.conf".source = ./conf/tmux/tmux.conf;
    "wofi/config".source = ./conf/wofi/config;
    "wofi/style.css".source = ./conf/wofi/style.css;

    "nvim" = {
      source = ./conf/nvim;
      recursive = false;
    };
  };

  home.activation.copyHyprlandConfig =
    lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      $DRY_RUN_CMD install -D -m 644 \
        ${./conf/hypr/hyprland.lua} \
        "$HOME/.config/hypr/hyprland.lua"
    '';
  home.activation.copyHyprpaperConfig =
    lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      $DRY_RUN_CMD install -D -m 644 \
        ${./conf/hypr/hyprpaper.conf} \
        "$HOME/.config/hypr/hyprpaper.conf"
        $DRY_RUN_CMD install -D -m 644 ${./conf/hypr/catalina.jpg} "$HOME/.config/hypr/catalina.jpg"
    '';
}
