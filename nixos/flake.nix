{
  description = "litterbox";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-26.11";
    nixpkgs-unstable.url = "github:nixos/nixpkgs/nixos-unstable";
    helium = {
      url = "github:oxcl/nix-flake-helium-browser";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    lucy = {
      url = "path:/home/cat/wayland/lucy";
      inputs.nixpkgs.follows = "nixpkgs-unstable";
      inputs.sswc.url = "path:/home/cat/wayland/sswc";
    };
    lucygit = {
      url = "git+https://git.1f2t.org/wayland/lucy";
      inputs.nixpkgs.follows = "nixpkgs-unstable";
    };
  };

  outputs = { nixpkgs, nixpkgs-unstable, ... }@inputs:
  let
    system = "x86_64-linux";
    pkgs-unstable = import nixpkgs-unstable {
      inherit system;
      config.allowUnfree = true;
    };

    mkHost = name: nixpkgs.lib.nixosSystem {
      inherit system;
      specialArgs = { inherit inputs pkgs-unstable; };
      modules = [ ./hosts/${name}/configuration.nix ];
    };
  in {
    nixosConfigurations = nixpkgs.lib.genAttrs [ "box" "bed" "bin" ] mkHost;
  };
}
