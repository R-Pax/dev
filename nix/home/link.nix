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

    "nvim".source = ./conf/nvim;
  };

  home.activation.copyHyprConfigs = lib.hm.dag.entryAfter [ "writeBoundary" ]
    (
      let
        hyprFiles = [
          "hyprland.lua"
          "hyprpaper.conf"
          "catalina.jpg"
          "patrickShaun.jpg"
        ];
      in
      lib.concatMapStringsSep "\n"
        (f: "$DRY_RUN_CMD install -D -m 644 ${./conf/hypr/${f}} \"$HOME/.config/hypr/${f}\"")
        hyprFiles
    );
}
