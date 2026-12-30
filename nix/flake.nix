
{
  description = "nixOS on M4 Mac mini using the Gravity 16K kernel";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";

    # Tested unstable revision for AirPlay 2 remote control. Keep this separate
    # from the stable system package set so only Shairport Sync and NQPTP move.
    nixpkgsUnstable.url = "github:NixOS/nixpkgs/23bf3288d87fd6d46b0f2ef6e7050b770839f5d6";

    # Use the Mesa version from Gravity Linux for proper M4 graphics support.
    firn = {
      url = "github:Youwes09/Firn/28da0767905094c9daa1bceeedbbf14a1161702a";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Prebuilt kernel inputs from gravity-nix-generated NixOS installations.
    gravityAssets = {
      url = "path:/etc/nixos/assets";
      flake = false;
    };

    # Source-only input for the reviewed Gravity audio packages. Do not import
    # gravity-nix's full hardware module or its unstable flake inputs.
    gravityNix = {
      url = "github:Youwes09/gravity-nix/fe26880e3e3e4d69740cb8f2093fa5b45ba62a40";
      flake = false;
    };

    home-manager = {
      url = "github:nix-community/home-manager/release-26.05";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Logitech device GUI, background agent, and NixOS integration.
    openlogi = {
      url = "github:AprilNEA/OpenLogi?dir=packaging";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Pinned launcher fork with the reviewed UI changes.
    vicinae = {
      url = "github:bflycomputer/vicinae/aec564e698ec4ef1cd74bf6e352d58cac0eba140";
    };
  };

  outputs = inputs@{ self, nixpkgs, home-manager, ... }:
    let
      system = "aarch64-linux";
      pkgs = nixpkgs.legacyPackages.${system};
      # Use the distributable Poly font for the fork's display text.
      vicinae = inputs.vicinae.packages.${system}.default.overrideAttrs (old: {
        patches = (old.patches or [ ]) ++ [ ./patches/vicinae-poly-font.patch ];
      });
    in {
      nixosConfigurations.nixos-m4 = nixpkgs.lib.nixosSystem {
        inherit system;
        specialArgs = { inherit inputs vicinae; };
        modules = [
          ./configuration.nix
          ./user.nix
	      ./filesystems.nix
          inputs.vicinae.nixosModules.default
          home-manager.nixosModules.default

          {
            home-manager.useGlobalPkgs = true;
            home-manager.useUserPackages = true;
	        home-manager.backupFileExtension = "backup";
            home-manager.users.pax = import ./home;
          }
        ];
      };

      packages.${system} = {
        nixos-install-tools = pkgs.nixos-install-tools;
        inherit vicinae;
      };
    };
}

