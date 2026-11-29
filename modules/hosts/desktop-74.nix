{
  inputs,
  config,
  lib,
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
      aspects.devenv
      aspects.ghostty
      aspects.herdr
      aspects.logseq
      aspects.k3s
      aspects.agent-substrate
      aspects.pi
      aspects.nono
      aspects.noctalia
      aspects.noctalia-plugin-k3s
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

    # This machine's wallpaper. It deliberately lives here rather than in the
    # noctalia aspect: the laptop should keep Noctalia's built-in wallpaper.
    # Noctalia merges every *.toml in ~/.config/noctalia, and wallpaper.default
    # is the initial wallpaper for every output. The image is vendored next to
    # the host module so the config does not depend on a file in ~/Downloads.
    hjem.users.welociraptor.xdg.config.files."noctalia/wallpaper.toml" = {
      text = ''
        [wallpaper.default]
        path = "${./_desktop-74/tokyo-night-cyberpunk-final-3440x1440.png}"
      '';
      clobber = true;
    };

    # k3s is an on-demand development cluster on this host, not a boot
    # dependency. The aspect installs the full k3s service; this removes it
    # from `multi-user.target`, so neither boot nor `nixos-rebuild switch`
    # starts it until it is asked for:
    #
    #   sudo systemctl start k3s
    #   sudo systemctl stop k3s
    #
    # Only `wantedBy` is cleared: once started, the unit's own Restart=always
    # and its ordering/dependencies still apply, and an explicit stop is not
    # undone. The admin kubeconfig at /etc/rancher/k3s/k3s.yaml and the
    # KUBECONFIG environment variable from the k3s aspect therefore only
    # become usable while the cluster is running.
    systemd.services.k3s.wantedBy = lib.mkForce [ ];

    # The first NixOS release installed on this machine. Never change it:
    # later releases migrate application data assuming this value.
    system.stateVersion = "26.05";
  };

  flake.nixosConfigurations.desktop-74 = inputs.nixpkgs.lib.nixosSystem {
    modules = [ aspects.host-desktop-74 ];
  };
}
