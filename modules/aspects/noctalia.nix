{
  flake.modules.nixos.noctalia =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      k3sWidget = config.programs.noctalia.k3sWidget.enable;

      # Desktop-only widgets are injected here rather than in a separate
      # Noctalia config file: Noctalia deep-merges TOML tables but replaces
      # arrays, so a second file would clobber `end` and `plugins.enabled`.
      endWidgets = [
        "notifications"
        "pkgvuln"
      ]
      ++ lib.optional k3sWidget "k3s"
      ++ [
        "battery"
        "control-center"
        "clock"
      ];
      enabledPlugins = [ "welociraptor/pkgvuln" ] ++ lib.optional k3sWidget "welociraptor/k3s";
      tomlArray = items: "[${lib.concatMapStringsSep ", " (item: "\"${item}\"") items}]";
      k3sWidgetConfig = lib.optionalString k3sWidget ''
        # Named instance of the k3s plugin's bar widget.
        [widget.k3s]
        type = "welociraptor/k3s:status"
      '';
    in
    {
      # The plugin itself, its panel and the polkit rule live in the
      # desktop-only `noctalia-plugin-k3s` aspect; this option is what places the
      # widget in the shared bar config.
      options.programs.noctalia.k3sWidget.enable = lib.mkEnableOption "the k3s status and control widget";

      config = {
        users.users.welociraptor.packages = with pkgs; [
          libnotify
          noctalia
        ];

        # Noctalia is a Wayland shell, so it has to outlive (and be stopped with)
        # the compositor session rather than be launched from an autostart hook.
        # UWSM already runs Hyprland as wayland-session@hyprland.desktop.target;
        # Noctalia's package ships this unit as an asset but does not install it,
        # and the generated hyprland.lua leaves its autostart block commented out.
        # Hooking into the session target makes it start with Hyprland and stop on
        # logout, instead of depending on an unmanaged exec-once line.
        systemd.user.services.noctalia = {
          description = "Noctalia Wayland shell";
          documentation = [ "https://github.com/noctalia-dev/noctalia" ];

          # From the unit shipped in the package's assets/noctalia.service.
          partOf = [ "graphical-session.target" ];
          before = [ "graphical-session.target" ];
          after = [ "wayland-session-waitenv.service" ];
          wantedBy = [ "wayland-session@hyprland.desktop.target" ];

          # systemd gives user units a minimal PATH (coreutils, findutils, grep, sed,
          # systemd) that does not include either profile. Noctalia spawns commands by
          # name: the pkgvuln plugin runs `pkgvuln-report` and `pkgvuln scan` via
          # execvp, and the launcher execs a desktop entry's `Exec=freelens` directly.
          # Applications installed in users.users.welociraptor.packages live in the
          # per-user profile, not the system one, so both have to be on PATH. The
          # default path is still appended by `enableDefaultPath`, so add these rather
          # than replacing it. The service `path` option turns each entry into a
          # `.../bin` directory itself, so the profile root is used here, not its bin.
          path = [
            config.system.path
            "/etc/profiles/per-user/welociraptor"
          ];

          serviceConfig = {
            Type = "notify";
            ExecStart = "${pkgs.noctalia}/bin/noctalia";
            Restart = "on-failure";
          };
        };

        # Screen lock + idle handling come from Noctalia itself: its lock screen
        # (PAM service "login") plus the idle behaviors below. No hyprlock/hypridle
        # needed. Noctalia reads every *.toml in ~/.config/noctalia/ and merges them.
        # Note: values written by Noctalia's own Settings UI land in
        # ~/.local/state/noctalia/settings.toml and take priority over this file.
        hjem.users.welociraptor.xdg.config.files."noctalia/idle.toml" = {
          text = ''
            # Screen saver: Noctalia's built-in idle manager and lock screen.
            # Timeouts are in seconds.

            [idle]
            # Order the named behaviors are evaluated in; unlisted ones are appended.
            behavior_order = ["lock", "screen-off", "suspend"]
            # Dim a click-through overlay for this long before the action fires.
            # 0 = run as soon as the compositor reports idle. Activity cancels it.
            pre_action_fade_seconds = 2.0

            # 5 min idle -> lock screen
            [idle.behavior.lock]
            timeout = 300
            action = "lock"
            enabled = true

            # 5.5 min idle -> monitors off; any activity turns them back on
            [idle.behavior.screen-off]
            timeout = 330
            action = "screen_off"
            enabled = true

            # 30 min idle -> lock, then suspend
            [idle.behavior.suspend]
            timeout = 1800
            action = "lock_and_suspend"
            enabled = true

            [lockscreen]
            enabled = true
            # Hold a logind sleep delay inhibitor and lock on PrepareForSleep, so
            # lid close / systemctl suspend lock too. No idle daemon needed.
            lock_before_suspend = true
            # pam_u2f is first in the "login" stack, which Noctalia's lock screen
            # authenticates against. By default Noctalia ignores Enter on an empty
            # password, so key-only unlock would need a dummy character first; this
            # lets "press Enter, touch the key" work (documented as the setting for
            # security-key PAM stacks). Harmless here because the login stack has no
            # pam_faillock, so failed empty submits cannot lock the account.
            allow_empty_password = true
          '';
        };

        # Noctalia plugin: a bar widget showing how many installed packages pkgvuln
        # matched, and a panel listing them. Noctalia discovers plugins dropped into
        # its data dir as the built-in "local" source, so no source has to be
        # registered; enabling the plugin and placing the widget happen in
        # config.toml below. The plugin directory stays a store symlink, which means
        # the plugin's hot-reload never fires - edits arrive by rebuilding, like the
        # rest of this configuration.
        hjem.users.welociraptor.xdg.data.files."noctalia/plugins/pkgvuln" = {
          source = ./noctalia/plugins/pkgvuln;
          # Earlier activations created this path as a real directory of per-file
          # links, so the directory link has to replace it.
          clobber = true;
        };

        # Noctalia's own config. `[plugins].enabled` is the declarative half of
        # plugin activation; the shell may write an app-owned override to
        # ~/.local/state/noctalia/settings.toml when a plugin is toggled in the GUI.
        hjem.users.welociraptor.xdg.config.files."noctalia/config.toml" = {
          text = ''
            [bar.default]
            scale =  0.85
            margin_ends = 0
            radius = 0

            # widgets
            widget_spacing = 8
            start = ["session", "launcher", "workspaces"]
            center = []
            end    = ${tomlArray endWidgets}

            # Named instance of the pkgvuln plugin's bar widget.
            [widget.pkgvuln]
            type = "welociraptor/pkgvuln:status"

            ${k3sWidgetConfig}
            [plugins]
            enabled = ${tomlArray enabledPlugins}
          '';
          # The file already exists as a regular file on this machine.
          clobber = true;
        };
      };
    };
}
