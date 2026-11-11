{
  flake.modules.nixos.ghostty = { pkgs, ... }: {
    users.users.welociraptor.packages = with pkgs; [
      ghostty
      jetbrains-mono
    ];

    hjem.users.welociraptor.xdg.config.files."ghostty/config.ghostty" = {
      text = ''
        font-family = "JetBrains Mono"
        font-size = 8
        theme = "TokyoNight Moon"

        window-padding-x = 8
        window-padding-y = 8
        background-opacity = 0.95
        cursor-style = block

        keybind = ctrl+shift+t=new_tab
        keybind = ctrl+shift+w=close_surface
      '';

      # The file already exists as a regular file on this machine.
      clobber = true;
    };
  };
}
