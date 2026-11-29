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
  flake.modules.nixos.host-laptop-31 = {
    imports = [
      aspects.nix
      aspects.boot
      aspects.network
      aspects.audio
      aspects.hardware-support
      aspects.fwupd
      aspects.security
      aspects.firefox
      aspects.desktop
      aspects.greetd
      aspects.shell
      aspects.user
      aspects.devenv
      aspects.ghostty
      aspects.herdr
      aspects.omnigraph
      aspects.omnigraph-cluster
      aspects.omnigraph-studio
      aspects.k3s
      aspects.pi
      aspects.nono
      aspects.noctalia
      aspects.pkgvuln

      inputs.hjem.nixosModules.default

      # Underscore-prefixed paths are skipped by import-tree: the generated
      # hardware scan is a plain NixOS module, not a flake-parts module.
      ./_laptop-31/hardware.nix
    ];

    # Host facts: identity and locale are properties of this machine, not
    # features borrowed from ../aspects.
    networking.hostName = "laptop-31";
    time.timeZone = "Europe/Helsinki";

    # The first NixOS release installed on this machine. Never change it:
    # later releases migrate application data assuming this value.
    system.stateVersion = "26.05";
  };

  flake.nixosConfigurations.laptop-31 = inputs.nixpkgs.lib.nixosSystem {
    modules = [ aspects.host-laptop-31 ];
  };
}
