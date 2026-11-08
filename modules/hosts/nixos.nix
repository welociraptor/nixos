{
  inputs,
  config,
  ...
}:
let
  aspects = config.flake.modules.nixos;
in
{
  # The machine's own module. It owns only what makes this machine itself:
  # hardware, host facts, and the list of aspects it borrows. Everything else
  # lives in ../aspects and is pulled in here by name.
  flake.modules.nixos.host-nixos = {
    imports = [
      aspects.nix
      aspects.overlays
      aspects.boot
      aspects.network
      aspects.audio
      aspects.hardware-support
      aspects.security
      aspects.firefox
      aspects.desktop
      aspects.greetd
      aspects.shell
      aspects.user
      aspects.hyprfm
      aspects.ghostty
      aspects.herdr
      aspects.pi
      aspects.noctalia
      aspects.pkgvuln
      inputs.hjem.nixosModules.default
      ../../configuration.nix
      # Underscore-prefixed paths are skipped by import-tree: the generated
      # hardware scan is a plain NixOS module, not a flake-parts module.
      ./_nixos/hardware.nix
    ];
  };

  flake.nixosConfigurations.nixos = inputs.nixpkgs.lib.nixosSystem {
    specialArgs = {
      inherit (inputs) hyprfm pkgvuln;
    };

    modules = [ aspects.host-nixos ];
  };
}