{
  flake.modules.nixos.user = { pkgs, ... }: {
    # Don't forget to set a password with ‘passwd’.
    users.users.welociraptor = {
      isNormalUser = true;
      extraGroups = [
        "wheel"
        "networkmanager"
      ];
      shell = pkgs.fish;

      # Things used from a terminal rather than owned by a feature.
      packages = with pkgs; [
        bat
        curl
        entr
        gh
        git
        jq
        nodejs_26
        vim
      ];
    };

    # hjem owns the declarative user files; each aspect contributes its own.
    hjem.users.welociraptor.enable = true;
  };
}
