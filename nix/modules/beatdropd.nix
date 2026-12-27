{ config, lib, pkgs, inputs, ... }:

let
  gravityPkgs = import (inputs.gravityNix.outPath + "/pkgs/scope.nix") pkgs;
  beatdropd = gravityPkgs.beatdropd;
  gravityAudio = gravityPkgs.gravity-audio;
  hasPackage = name: lib.any (p: lib.getName p == name);

  ucm = pkgs.symlinkJoin {
    name = "gravity-alsa-ucm";
    paths = [
      pkgs.alsa-ucm-conf-asahi
      gravityAudio
    ];
  };
  ucmEnvironment.ALSA_CONFIG_UCM2 = "${ucm}/share/alsa/ucm2";
in
{
  assertions = [
    {
      assertion = config.services.pipewire.enable && config.services.pipewire.wireplumber.enable;
      message = "Gravity audio needs PipeWire with WirePlumber.";
    }
    {
      assertion = !hasPackage "speakersafetyd" config.systemd.packages;
      message = "Gravity audio conflicts with speakersafetyd; beatdropd replaces it.";
    }
    {
      assertion =
        !hasPackage "asahi-audio" (
          config.services.pipewire.configPackages ++ config.services.pipewire.wireplumber.configPackages
        );
      message = "Gravity audio conflicts with asahi-audio; beatdropd and gravity-audio replace it.";
    }
  ];

  services = {
    pipewire.wireplumber.configPackages = [ beatdropd gravityAudio ];
    udev.packages = [ beatdropd ];
  };

  security.rtkit.enable = true;
  environment.variables = ucmEnvironment;

  systemd = {
    packages = [ beatdropd ];
    services = {
      pipewire.environment = ucmEnvironment;
      wireplumber.environment = ucmEnvironment;
    };
    user.services = {
      pipewire.environment = ucmEnvironment;
      wireplumber.environment = ucmEnvironment;
    };
  };

  users = {
    users.beatdropd = {
      isSystemUser = true;
      group = "beatdropd";
      extraGroups = [ "audio" ];
      home = "/var/lib/beatdropd";
      description = "Gravity speaker protection daemon";
    };
    groups.beatdropd = { };
  };

  # Test variant: unit files are installed but not enabled. After activation,
  # start them manually with runtime-only zero-volume overrides.
}
