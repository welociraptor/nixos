{
  flake.modules.nixos.logseq =
    { lib, pkgs, ... }:
    let
      # Logseq 2.0.x (the new "DB version", currently in Beta Testing) is the
      # newest upstream release but is not packaged in nixpkgs yet. Wrap the
      # official Linux AppImage here instead.
      version = "2.0.2";
      src = pkgs.fetchurl {
        url = "https://github.com/logseq/logseq/releases/download/${version}/Logseq-linux-x86_64-${version}.AppImage";
        hash = "sha256-EzVyVib2y/vzsAt3Q6YDVtLX2tEjzwC7+XSpvu9VaHA=";
      };
      contents = pkgs.appimageTools.extract {
        pname = "logseq";
        inherit version src;
      };
      logseq = pkgs.appimageTools.wrapType2 {
        pname = "logseq";
        inherit version src;

        # Tray/menu integration libraries used by Logseq.
        extraPkgs =
          p: with p; [
            libappindicator
            libnotify
          ];

        extraInstallCommands = ''
          install -m 444 -D ${contents}/logseq.desktop \
            $out/share/applications/logseq.desktop
          substituteInPlace $out/share/applications/logseq.desktop \
            --replace-fail 'Exec=AppRun' 'Exec=logseq'
          cp -r ${contents}/usr/share/icons $out/share/icons
        '';

        meta = {
          description = "Privacy-first, open-source platform for knowledge management and collaboration (2.0 DB version, beta)";
          homepage = "https://github.com/logseq/logseq";
          license = lib.licenses.agpl3Only;
          mainProgram = "logseq";
          platforms = [ "x86_64-linux" ];
        };
      };
    in
    {
      users.users.welociraptor.packages = [ logseq ];

      # Make Electron apps (including Logseq) run natively under Wayland
      # (Hyprland) via the Ozone platform hint instead of XWayland.
      environment.sessionVariables.ELECTRON_OZONE_PLATFORM_HINT = "auto";
    };
}
