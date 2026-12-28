{ lib, pkgs, ... }:

{
  home.file.".zshrc".source = ./conf/zsh/.zshrc;
  home.file.".gitconfig".source = ./conf/git/.gitconfig;
  home.file.".local/share/fonts/vicinae/Poly-Regular.ttf".source = ./conf/fonts/Poly-Regular.ttf;
  home.file.".local/share/fonts/vicinae/OFL-Poly.txt".source = ./conf/fonts/OFL-Poly.txt;
  home.file.".local/share/fonts/vicinae/Onest-Variable.ttf".source = ./conf/fonts/Onest-Variable.ttf;
  home.file.".local/share/fonts/vicinae/OFL-Onest.txt".source = ./conf/fonts/OFL-Onest.txt;
  home.file.".local/share/fonts/vicinae/AdventPro-Variable.ttf".source = ./conf/fonts/AdventPro-Variable.ttf;
  home.file.".local/share/fonts/vicinae/OFL-AdventPro.txt".source = ./conf/fonts/OFL-AdventPro.txt;

  home.sessionVariables.VICINAE_OVERRIDES = "${./conf/vicinae/config.json}";

  xdg.configFile = {
    "ghostty/config.ghostty" = {
      source = ./conf/ghostty/config.ghostty;
      force = true;
    };

    "tmux/tmux.conf".source = ./conf/tmux/tmux.conf;

    "fastfetch/config.jsonc".source = ./conf/fastfetch/config.jsonc;
    "fastfetch/snezhnaya.txt".source = ./conf/fastfetch/snezhnaya.txt;

    "quickshell/pond-clock".source = ./conf/quickshell/pond-clock;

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
          "beach.jpg"
        ];
      in
      lib.concatMapStringsSep "\n"
        (f: "$DRY_RUN_CMD install -D -m 644 ${./conf/hypr/${f}} \"$HOME/.config/hypr/${f}\"")
        hyprFiles
    );

  home.activation.refreshVicinaeFonts = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    $DRY_RUN_CMD ${pkgs.fontconfig}/bin/fc-cache -f "$HOME/.local/share/fonts/vicinae"
  '';
}
