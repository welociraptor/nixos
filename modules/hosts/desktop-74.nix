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
  flake.modules.nixos.host-desktop-74 = {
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
      aspects.ghostty
      aspects.herdr
      aspects.logseq
      aspects.pi
      aspects.noctalia
      aspects.pkgvuln

      inputs.hjem.nixosModules.default

      # Underscore-prefixed paths are skipped by import-tree: the generated
      # hardware scan is a plain NixOS module, not a flake-parts module.
      ./_desktop-74/hardware.nix
    ];

    # Host facts: identity and locale are properties of this machine, not
    # features borrowed from ../aspects.
    networking.hostName = "desktop-74";
    time.timeZone = "Europe/Helsinki";

    # Allow a Bluetooth keyboard/mouse to reconnect with less delay when it
    # comes back (e.g. flipping the keyboard switch to BT). Rendered into
    # /etc/bluetooth/main.conf as [General] FastConnectable = true.
    hardware.bluetooth.settings.General.FastConnectable = true;

    # The first NixOS release installed on this machine. Never change it:
    # later releases migrate application data assuming this value.
    system.stateVersion = "26.05";
  };

  flake.nixosConfigurations.desktop-74 = inputs.nixpkgs.lib.nixosSystem {
    modules = [ aspects.host-desktop-74 ];
  };
}
