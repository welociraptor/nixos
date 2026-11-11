{
  flake.modules.nixos.desktop = { pkgs, ... }: {
    programs.hyprland = {
      enable = true;
      withUWSM = true;
      xwayland.enable = true;
    };

    # Polkit authentication agent. Nothing was registered to answer polkit's
    # `auth` requests, so they fail immediately instead of showing a password
    # dialog (nmcli said "Insufficient privileges" rather than prompting).
    # hyprpolkitagent ships its unit in share/systemd/user, which
    # `systemd.packages` does not pick up, so the unit is declared here.
    systemd.user.services.hyprpolkitagent = {
      description = "Hyprland Polkit Authentication Agent";
      partOf = [ "graphical-session.target" ];
      after = [ "graphical-session.target" ];
      wantedBy = [ "graphical-session.target" ];
      serviceConfig = {
        ExecStart = "${pkgs.hyprpolkitagent}/libexec/hyprpolkitagent";
        Slice = "session.slice";
        TimeoutStopSec = "5s";
        Restart = "on-failure";
      };
    };
  };
}
