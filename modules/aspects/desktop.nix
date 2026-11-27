{
  flake.modules.nixos.desktop =
    { pkgs, ... }:
    let
      # Not packaged in nixpkgs. The repository is already laid out as an
      # XCursor theme, so the install phase only has to put it under the icon
      # theme directory.
      bibata-modern-tokyonight = pkgs.stdenvNoCC.mkDerivation {
        pname = "bibata-modern-tokyonight";
        version = "0-unstable-2023-10-27";

        src = pkgs.fetchFromGitHub {
          owner = "Gandharikos";
          repo = "Bibata-Modern-TokyoNight";
          rev = "de81950bb063ad97f6487eaaabf01fee6719f248";
          hash = "sha256-JYxBC1mmkOHWvlFX0HlSpMcUUAF8ORj9FgQOdCDEze4=";
        };

        dontBuild = true;
        installPhase = ''
          runHook preInstall
          install -d "$out/share/icons/Bibata-Modern-TokyoNight"
          cp -r cursors index.theme cursor.theme "$out/share/icons/Bibata-Modern-TokyoNight/"
          runHook postInstall
        '';

        meta = {
          description = "Tokyo Night recoloring of the Bibata Modern cursor theme";
          homepage = "https://github.com/Gandharikos/Bibata-Modern-TokyoNight";
          license = pkgs.lib.licenses.mit;
          platforms = pkgs.lib.platforms.linux;
        };
      };
    in
    {
      programs.hyprland = {
        enable = true;
        withUWSM = true;
        xwayland.enable = true;
      };

      # Cursor theme for all sessions on the machines that import this aspect.
      # Hyprland reads XCURSOR_THEME at startup; the package installs the theme
      # into /run/current-system/sw/share/icons, which is in XDG_DATA_DIRS.
      environment.systemPackages = [ bibata-modern-tokyonight ];
      environment.sessionVariables = {
        XCURSOR_THEME = "Bibata-Modern-TokyoNight";
        XCURSOR_SIZE = "24";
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
