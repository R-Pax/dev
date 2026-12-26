{ config, lib, pkgs, inputs, vicinae, ... }:

let
  kernelRelease = "7.3.0-544.gravity.fc44.aarch64+16k";

  # Prebuilt kernel inputs supplied by gravity-nix-generated NixOS installs.
  gravityAssets = inputs.gravityAssets.outPath;

  # Read the configuration of the prebuilt Gravity kernel.
  kernelConfigLines = lib.splitString "\n" (builtins.readFile (gravityAssets + "/kernel.config"));
  kernelConfigEntries = lib.concatMap (line:
    let
      enabled = builtins.match "CONFIG_([A-Za-z0-9_]+)=(.*)" line;
      disabled = builtins.match "# CONFIG_([A-Za-z0-9_]+) is not set" line;
    in
      if enabled != null then [
        {
          name = builtins.elemAt enabled 0;
          value = builtins.elemAt enabled 1;
        }
      ] else if disabled != null then [
        {
          name = builtins.elemAt disabled 0;
          value = "n";
        }
      ] else [ ]
  ) kernelConfigLines;
  kernelConfigValues = builtins.listToAttrs kernelConfigEntries;
  kernelConfig = rec {
    getValue = option: kernelConfigValues.${option} or "n";
    isSet = option: getValue option != "n";
    isYes = option: getValue option == "y";
    isNo = option: getValue option == "n";
    isModule = option: getValue option == "m";
    isEnabled = option: isYes option || isModule option;
  };

  # Use the existing M4-compatible Gravity kernel instead of the generic NixOS kernel.
  kernelBase = pkgs.stdenvNoCC.mkDerivation {
    pname = "gravity-m4-kernel";
    version = "7.3.0";
    outputs = [ "out" "modules" "dev" ];
    dontUnpack = true;
    dontBuild = true;
    dontStrip = true;
    dontFixup = true;

    installPhase = ''
      mkdir -p "$out/lib/firmware"
      install -m 0644 ${gravityAssets + "/vmlinuz"} "$out/Image"
      mkdir -p "$modules/lib/modules/${kernelRelease}"
      cp -a ${gravityAssets + "/modules"}/. "$modules/lib/modules/${kernelRelease}/"
      test -s "$modules/lib/modules/${kernelRelease}/modules.dep"
      # Provide the directory expected by NixOS; no kernel headers are needed.
      mkdir -p "$dev/lib/modules/${kernelRelease}/build"
    '';

    passthru = {
      modDirVersion = kernelRelease;
      target = "Image";
      # Expose the original kernel configuration for NixOS compatibility.
      features = { };
      config = kernelConfig;
      configfile = gravityAssets + "/kernel.config";
    };

    meta.platforms = [ "aarch64-linux" ];
  };

  # Adapt the prebuilt kernel to the interface expected by NixOS.
  kernel = kernelBase // {
    stdenv = pkgs.stdenv;
    isLTS = false;
    isZen = false;
    modDirVersion = kernelRelease;
    target = "Image";
    features = { };
    config = kernelConfig;
    configfile = gravityAssets + "/kernel.config";
    commonMakeFlags = [ ];
    kernelOlder = version: lib.versionOlder kernelBase.version version;
    kernelAtLeast = version: lib.versionAtLeast kernelBase.version version;
    override = _: kernel;
  };

  # Create the NixOS package set for this kernel.
  kernelPackages = pkgs.linuxKernel.packagesFor kernel;

  # AirPlay 2 remote control requires the newer Shairport Sync/NQPTP pair.
  airplayPkgs = inputs.nixpkgsUnstable.legacyPackages.${pkgs.stdenv.hostPlatform.system};

  # Include the vendor firmware required by the M4 hardware.
  vendorFirmware = pkgs.runCommand "gravity-m4-vendor-firmware" { } ''
    mkdir -p "$out/lib/firmware"
    cp -a ${gravityAssets + "/firmware/vendor"} "$out/lib/firmware/vendor"
    test -f "$out/lib/firmware/vendor/.vendorfw.manifest"
  '';
  helium = pkgs.callPackage ./applications/helium.nix { };
  vesktop = pkgs.callPackage ./applications/vesktop.nix { };
  signal = pkgs.callPackage ./applications/signal.nix { };

in {
  imports = [ ./applications/nym.nix ./boot.nix ];

  programs.vicinae.input-server = {
    enable = true;
    package = vicinae;
  };

  nixpkgs.hostPlatform = "aarch64-linux";
  system.stateVersion = "26.05";

  # Use the M4-compatible Mesa version from Firn, and a current UxPlay release.
  nixpkgs.overlays = [
    (final: prev: {
      mesa = final.callPackage (inputs.firn.outPath + "/pkgs/mesa") {
        mesa = prev.mesa;
      };

      uxplay = prev.uxplay.overrideAttrs (old: {
        version = "1.73.7";
        src = prev.fetchFromGitHub {
          owner = "FDH2";
          repo = "UxPlay";
          rev = "v1.73.7";
          hash = "sha256-S4E2PB8Wgtv5BZ/WVHE0wm1kuhqpyXsV48MI20prZ+I=";
        };
      });

      # HDMI-hotplug fix: backport of upstream aquamarine PR #406 (GBM-platform
      # fallback + stop requiring a renderer when it cannot be created).
      # Fixes: monitor power-off -> permanent "No signal" until the mac rebooted.
      # nix applies the patch automatically at build time.
      # Remove when nixpkgs ships aquamarine containing #406 with a matching hyprland.
      # I know I'll forget lol
      aquamarine = prev.aquamarine.overrideAttrs (old: {
        patches = (old.patches or [ ]) ++ [ ./patches/aquamarine-0.11.0-hdmi.patch ];
      });
    })
  ];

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

  # Reuse the working Gravity kernel and its modules.
  boot.kernelPackages = kernelPackages;
  system.boot.loader.kernelFile = "Image";
  system.boot.loader.initrdFile = "initrd";
  boot.kernelParams = [ "rootwait" "idle=nop" "arm64.nowfxt" ];

  # Use the kernel's built-in drivers and vendor firmware in the initrd.
  boot.initrd.enable = true;
  boot.initrd.systemd.enable = true;
  boot.initrd.systemd.emergencyAccess = true;
  boot.initrd.includeDefaultModules = false;
  boot.initrd.availableKernelModules = [ ];
  boot.initrd.kernelModules = [ ];
  boot.initrd.compressor = "zstd";
  boot.initrd.extraFirmwarePaths = [ "vendor" ];
  hardware.enableRedistributableFirmware = true;
  hardware.firmware = [ vendorFirmware ];

  # Use the device tree supplied by Gravity.
  hardware.deviceTree.enable = false;

  # The Gravity installer owns the ESP-side chain, boot.nix stages the
  # kernel, initrd and native GRUB entry on each switch.
  boot.loader.grub.enable = false;
  boot.loader.systemd-boot.enable = false;
  boot.loader.efi.canTouchEfiVariables = false;

  # Enable graphics and the Hyprland desktop.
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

  # Enable audio services.
  # alsa.enable provides the ALSA "default" device that forwards to PipeWire,
  # which Shairport Sync below relies on.
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    pulse.enable = true;
    wireplumber.enable = true;
  };

  # Enable Bluetooth and power management.
  hardware.bluetooth.enable = true;
  services.blueman.enable = true;
  services.upower.enable = true;

  # Enable system programs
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

  # Enable Docker virtualisation
  virtualisation.docker.enable = true;

  # Add the docker user to groups
  users.users.pax.extraGroups = [ "docker" ];

  # Shairport 
  #
  # On the latest Gravity 543 kernel, opening the Mac mini sound card directly through
  # ALSA (hw:/plughw:) fails with "Operation not permitted". PipeWire can drive
  # the card, so shairport plays through the ALSA "default" device, which
  # PipeWire provides. That device only exists inside the user's session, so
  # this runs as a user service (it starts when pax logs in) instead of the
  # system-wide services.shairport-sync module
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
    in {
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

  # Install Geist Mono Nerd Font
  fonts.packages = with pkgs; [
    nerd-fonts.geist-mono
  ];

  # Make Geist Mono the system-wide default monospace family
  fonts.fontconfig.defaultFonts.monospace = [
    "GeistMono Nerd Font Mono"
  ];

  # Install system applications.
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
  ] ++ [ vicinae ];

  # Enable flakes and the new Nix command.
  nix.settings.experimental-features = [ "nix-command" "flakes" ];

  # Avoid waiting for NetworkManager during boot.
  systemd.services.NetworkManager-wait-online.enable = false;

  programs.appimage = {
    enable = true;
    binfmt = true;
  };
}
