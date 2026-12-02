{
  flake.modules.nixos.network = {
    # Configure network connections interactively with nmcli or nmtui.
    networking.networkmanager.enable = true;

    # The default is already true, but this aspect owns networking, so state
    # it: a future module must not be able to silently turn the firewall off.
    # Nothing is opened here on purpose - the k3s module deliberately opens
    # no ports, and no service on these hosts needs a LAN listener.
    networking.firewall.enable = true;
  };
}
