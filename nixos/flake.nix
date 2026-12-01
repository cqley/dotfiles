{
  description = "litterbox";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-26.05";
    nixpkgs-unstable.url = "github:nixos/nixpkgs/nixos-unstable";
    helium = {
      url = "github:oxcl/nix-flake-helium-browser";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = { self, nixpkgs, nixpkgs-unstable, helium, ... }:
  let
    system = "x86_64-linux";
    pkgs-unstable = import nixpkgs-unstable {
      inherit system;
      config.allowUnfree = true;
    };

    heliumPkg = helium.packages.${system}.helium.overrideAttrs (old: rec {
      version = "0.22.4.1";
      src = nixpkgs.legacyPackages.${system}.fetchurl {
        url = "https://github.com/imputnet/helium-linux/releases/download/${version}/helium-bin_${version}-1_amd64.deb";
        hash = "sha256-78vTqSQsaXs0t5OWxSKXA407n0L+23kOpLS+n/EbuKk=";
      };
    });

    browser = [
      helium.nixosModules.default
      {
        programs.helium = {
          enable = true;
          package = heliumPkg;
        };
      }
    ];

    mkHost = name: extra: nixpkgs.lib.nixosSystem {
      inherit system;
      specialArgs = { inherit pkgs-unstable; };
      modules = [ ./hosts/${name}/configuration.nix ] ++ extra;
    };
  in {
    nixosConfigurations = {
      box = mkHost "box" browser;
      bed = mkHost "bed" browser;
      bin = mkHost "bin" [ ];
    };
  };
}
