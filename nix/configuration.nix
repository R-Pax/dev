{ pkgs, inputs, vicinae, ... }:

let
  # AirPlay 2 remote control requires the newer Shairport Sync/NQPTP pair.
  airplayPkgs = inputs.nixpkgsUnstable.legacyPackages.${pkgs.stdenv.hostPlatform.system};

  helium = pkgs.callPackage ./applications/helium.nix { };
  vesktop = pkgs.callPackage ./applications/vesktop.nix { };
  signal = pkgs.callPackage ./applications/signal.nix { };
  openlogi = inputs.openlogi.packages.${pkgs.stdenv.hostPlatform.system}.default;
in
{
  # Kernel, boot, firmware, graphics drivers and filesystems come from
  # gravity-nix.nixosModules.image (imported in flake.nix).
  imports = [
    ./applications/nym.nix
  ];

  programs.vicinae.input-server = {
    enable = true;
    package = vicinae;
  };

  nixpkgs.hostPlatform = "aarch64-linux";
  system.stateVersion = "26.11";

  networking.hostName = "nixos-m4";
  networking.networkmanager.enable = true;
  time.timeZone = "Europe/Amsterdam";
  i18n.defaultLocale = "en_US.UTF-8";
  console.keyMap = "us";

  services.avahi = {
    enable = true;
    allowInterfaces = [ "end0" ];
    publish = {
      enable = true;
      userServices = true;
    };
  };

  # UxPlay defaults
  environment.etc."uxplayrc".text = ''
    n nixOS
    fs
    p 7102
  '';

  environment.variables.UXPLAYRC = "/etc/uxplayrc";

  services.openssh = {
    enable = true;
    settings = {
      PasswordAuthentication = true;
      PermitRootLogin = "no";
    };
  };

  # AirPlay firewall rules
  networking.firewall.interfaces."end0" = {
    allowedTCPPorts = [
      22
      3689
      5000
      7000
      # UxPlay ports
      7102
      7103
      7104
    ];

    allowedUDPPorts = [
      319
      320
      5353
      # UxPlay uses the same configured port range for UDP.
      7102
      7103
      7104
    ];

    allowedTCPPortRanges = [
      { from = 32768; to = 60999; }
    ];

    allowedUDPPortRanges = [
      { from = 6000; to = 6009; }
      { from = 32768; to = 60999; }
    ];
  };

  # Graphics and the Hyprland desktop.
  hardware.graphics.enable = true;
  services.xserver.enable = true;
  services.xserver.xkb.layout = "us";
  programs.hyprland.enable = true;
  programs.hyprland.xwayland.enable = true;
  services.displayManager.sddm.enable = true;
  services.displayManager.sddm.wayland.enable = true;
  services.displayManager.defaultSession = "hyprland";
  xdg.portal.enable = true;
  xdg.portal.extraPortals = [ pkgs.xdg-desktop-portal-hyprland ];
  security.polkit.enable = true;

  # Audio services.
  # alsa.enable provides the ALSA "default" device that forwards to PipeWire,
  # which Shairport Sync below relies on.
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    pulse.enable = true;
    wireplumber.enable = true;
  };

  # Bluetooth and power management.
  hardware.bluetooth.enable = true;
  services.blueman.enable = true;
  services.upower.enable = true;

  programs.zsh = {
    enable = true;
    syntaxHighlighting = {
      enable = true;
      styles = {
        builtin = "fg=3";
        hashed-command = "fg=3";
        function = "fg=3";
        alias = "fg=3";
        unknown-token = "fg=7";
      };
    };
  };
  programs.nix-ld.enable = true;

  # Docker
  virtualisation.docker.enable = true;
  users.users.pax.extraGroups = [ "docker" ];

  # Shairport
  #
  # On the Gravity 543 kernel, opening the Mac mini sound card directly through
  # ALSA (hw:/plughw:) failed with "Operation not permitted". PipeWire can drive
  # the card, so shairport plays through the ALSA "default" device, which
  # PipeWire provides. That device only exists inside the user's session, so
  # this runs as a user service (it starts when pax logs in) instead of the
  # system-wide services.shairport-sync module.
  services.shairport-sync.enable = false;

  systemd.user.services.shairport-sync =
    let
      shairportConf = pkgs.writeText "shairport-sync.conf" ''
        general = {
          name = "nixOS Audio";
          output_backend = "alsa";
          interpolation = "soxr";
          mdns_backend = "avahi";
          interface = "end0";
          port = 7000;
        };

        alsa = {
          output_device = "default";
        };

        metadata = {
          enabled = "yes";
          include_cover_art = "yes";
          pipe_name = "/tmp/shairport-sync-metadata";
        };
      '';

      shairportPackage = airplayPkgs.shairport-sync.override {
        enableAirplay2 = true;
      };
    in
    {
      description = "Shairport Sync (AirPlay 2) through PipeWire";
      wantedBy = [ "default.target" ];
      after = [ "pipewire.service" "wireplumber.service" ];

      serviceConfig = {
        ExecStart = "${shairportPackage}/bin/shairport-sync -c ${shairportConf}";
        Restart = "on-failure";
        RestartSec = "5s";
      };
    };

  # AirPlay 2 timing daemon
  systemd.services.nqptp = {
    description = "Network PTP for Shairport Sync";
    wantedBy = [ "multi-user.target" ];
    after = [ "network.target" ];

    serviceConfig = {
      ExecStart = "${airplayPkgs.nqptp}/bin/nqptp";
      Restart = "on-failure";
      RestartSec = "5s";
    };
  };

  fonts.packages = with pkgs; [
    nerd-fonts.geist-mono
    geist-font
  ];

  fonts.fontconfig.defaultFonts.monospace = [
    "GeistMono Nerd Font Mono"
  ];

  environment.systemPackages = with pkgs; [
    git
    ghostty
    kitty
    neovim
    zsh
    tmux
    ffmpeg
    cava
    docker
    helium
    signal
    vesktop
    fastfetch
    python3
    cargo
    rustc
    gcc
    waybar
    quickshell
    grim
    slurp
    wl-clipboard
    pavucontrol
    alsa-utils
    brightnessctl
    hyprpaper
    playerctl
    uxplay
  ] ++ [ vicinae openlogi ];

  # OpenLogi's udev rules for HID device access.
  services.udev.packages = [ openlogi ];

  nix.settings.experimental-features = [ "nix-command" "flakes" ];

  # Avoid waiting for NetworkManager during boot.
  systemd.services.NetworkManager-wait-online.enable = false;

  programs.appimage = {
    enable = true;
    binfmt = true;
  };
}
