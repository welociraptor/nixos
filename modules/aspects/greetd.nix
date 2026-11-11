{
  flake.modules.nixos.greetd = { lib, pkgs, ... }: {
    services.greetd = {
      enable = true;
      # tuigreet draws a TUI, so keep boot messages from clobbering it.
      useTextGreeter = true;
      settings = {
        # Deliberately no `initial_session`: that is greetd's autologin, so the
        # greeter never appeared. With only `default_session`, greetd starts
        # tuigreet on VT1 and authentication goes through PAM service "greetd"
        # (which substacks "login"), i.e. normal username/password login.
        # `restart` defaults to true once initial_session is absent, so logging
        # out of Hyprland returns to the greeter instead of a dead VT.
        default_session = {
          command = "${lib.getExe pkgs.tuigreet} --time --cmd 'uwsm start hyprland.desktop'";
          user = "greeter";
        };
      };
    };
  };
}
