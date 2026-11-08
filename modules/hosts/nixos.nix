{
  inputs,
  ...
}:
{
  flake.nixosConfigurations.nixos = inputs.nixpkgs.lib.nixosSystem {
    specialArgs = {
      inherit (inputs) hyprfm pkgvuln;
    };

    modules = [
      inputs.hjem.nixosModules.default
      ../../configuration.nix
      ../../hardware-configuration.nix
    ];
  };
}