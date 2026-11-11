{
  flake.modules.nixos.network = {
    # Configure network connections interactively with nmcli or nmtui.
    networking.networkmanager.enable = true;
  };
}
