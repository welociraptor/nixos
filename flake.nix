{
  description = "A very basic flake";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    hjem = {
      url = "github:feel-co/hjem";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    hyprfm = {
      url = "github:soyeb-jim285/hyprfm";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    pkgvuln = {
      url = "github:welociraptor/pkgvuln";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = { nixpkgs, hjem, hyprfm, pkgvuln, ... }: {
    nixosConfigurations.nixos = nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      specialArgs = { inherit hyprfm pkgvuln; };
      modules = [
        hjem.nixosModules.default
        ./configuration.nix
        ./hardware-configuration.nix
      ];
    };  
  };
}

