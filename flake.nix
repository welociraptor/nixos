{
  description = "NixOS configuration for welociraptor's machine";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-parts.url = "github:hercules-ci/flake-parts";
    import-tree.url = "github:denful/import-tree";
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

  outputs =
    inputs:
    inputs.flake-parts.lib.mkFlake { inherit inputs; } (inputs.import-tree ./modules);
}