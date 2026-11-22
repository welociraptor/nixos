{
  flake.modules.nixos.boot = { pkgs, ... }: {
    boot.loader.systemd-boot.enable = true;
    boot.loader.efi.canTouchEfiVariables = true;

    # Bound the boot menu directly instead of relying on gc age, so entries
    # stay limited even when a burst of rebuilds outpaces store collection.
    boot.loader.systemd-boot.configurationLimit = 10;

    # Use latest kernel.
    boot.kernelPackages = pkgs.linuxPackages_latest;
  };
}
