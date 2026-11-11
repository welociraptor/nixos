{
  inputs,
  ...
}:
{
  flake.modules.nixos.hyprfm = { pkgs, ... }: {
    users.users.welociraptor.packages = [
      inputs.hyprfm.packages.${pkgs.stdenv.hostPlatform.system}.default
    ];

    # gvfs daemons are D-Bus-activated session services; they can't live in the
    # hyprfm closure. Needed for sftp:// smb:// and mtp:// in the sidebar.
    services.gvfs.enable = true;
  };
}
