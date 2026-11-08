# Edit this configuration file to define what should be installed on
# your system. Help is available in the configuration.nix(5) man page, on
# https://search.nixos.org/options and in the NixOS manual (`nixos-help`).

{
  config,
  lib,
  pkgs,
  hyprfm,
  ...
}:

let
  # `track-packages` snapshots every package version in the Nix closures into
  # a SQLite database. The Python source is installed as /etc/track-packages.py.
  trackPackages = pkgs.writeShellScriptBin "track-packages" ''
    exec ${pkgs.python315}/bin/python3 /etc/track-packages.py "$@"
  '';

  # `pkgvuln` matches those snapshots against NVD/OSV/KEV/EPSS advisories in the
  # same database. It is a package directory rather than a single file, so it is
  # copied into the store and put on PYTHONPATH (`-m pkgvuln` needs the parent).
  # Copies only the source and data files: the store keeps sources read-only,
  # so anything copied wholesale (including __pycache__) cannot be cleaned up.
  # overrides.toml is package data (loaded next to pkgvuln/overrides.py).
  pkgvulnPy = pkgs.runCommand "pkgvuln-python" { } ''
    mkdir -p $out/pkgvuln
    cd ${./pkgvuln}
    find . -name '*.py' -exec install -D -m 0444 {} "$out/pkgvuln/{}" \;
    find . -name '*.toml' -exec install -D -m 0444 {} "$out/pkgvuln/{}" \;
  '';
  pkgvuln = pkgs.writeShellScriptBin "pkgvuln" ''
    export PYTHONPATH=${pkgvulnPy}
    # -P: do not prepend the working directory to sys.path, otherwise a checkout
    # containing ./pkgvuln/ shadows the installed one.
    exec ${pkgs.python315}/bin/python3 -P -m pkgvuln "$@"
  '';

  # Both units below write the same SQLite database. The path is passed
  # explicitly: a system unit has no XDG_DATA_HOME, so without it the scripts
  # would fall back to $HOME/.local/share anyway, but a unit running as root
  # would silently invent a second database under /root.
  packageVersionsDb = "/home/welociraptor/.local/share/package-versions/packages.db";

  # Machine-readable report for the Noctalia widget. It reuses the whitelist the
  # systemd unit passes, so the widget cannot disagree with the unit about what
  # is a finding, and the plugin needs no store paths of its own. Exit 0/2/3 all
  # mean "a report was produced" (clean / findings / whitelisted only); anything
  # else is a failure the widget shows instead of a stale number.
  pkgvulnReport = pkgs.writeShellScriptBin "pkgvuln-report" ''
    ${pkgvuln}/bin/pkgvuln report --json -w ${./pkgvuln/whitelist.toml} "$@"
    status=$?
    case "$status" in
      0|2|3) exit 0 ;;
      *) exit "$status" ;;
    esac
  '';
in
{
  nix.settings.experimental-features = [ "nix-command" "flakes" ];

  # brotli 1.2.0's decoder has CVE-2026-111497 (CISA KEV, 9.8), reachable here
  # through freetype (WOFF2 web fonts) and curl (br content encoding). It is
  # deliberately NOT overridden: brotli's hash feeds freetype, curl, gtk4,
  # qtbase and nodejs, so the overlay forces firefox-unwrapped to be compiled
  # from source - an unreliable multi-hour build on 4 cores and 7 GB of RAM.
  # nixpkgs master already ships 1.2.1, so the fix arrives through the binary
  # cache once nixos-unstable picks it up.
  nixpkgs.overlays = [
    (final: prev: {
      # pi-coding-agent is a leaf, and the only thing pulling pkgs.nodejs
      # (24.21.0), which vendors brotli 1.2.0 - the same CVE. `nodejs` is an
      # argument of buildNpmPackage rather than of the package, so the npm
      # builder has to be swapped instead of calling .override on the package.
      # Build it on the nodejs_26 that is already in the user profile: one
      # derivation rebuilds and nodejs-24 leaves the closure.
      pi-coding-agent =
        final.callPackage "${final.path}/pkgs/by-name/pi/pi-coding-agent/package.nix" {
          buildNpmPackage = final.buildNpmPackage.override {
            nodejs = final.nodejs_26;
          };
        };
    })
  ];
  imports =
    [ # Include the results of the hardware scan.
      ./hardware-configuration.nix
    ];

  # Use the systemd-boot EFI boot loader.
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  # Use latest kernel.
  boot.kernelPackages = pkgs.linuxPackages_latest;

  # networking.hostName = "nixos"; # Define your hostname.

  # Configure network connections interactively with nmcli or nmtui.
  networking.networkmanager.enable = true;

  # Set your time zone.
  time.timeZone = "Europe/Helsinki";

  # Enable CUPS to print documents.
  # services.printing.enable = true;

  services.pipewire = {
    enable = true;
    pulse.enable = true;
  };

  services.libinput.enable = true;

  # gvfs daemons are D-Bus-activated session services; they can't live in the
  # hyprfm closure. Needed for sftp:// smb:// and mtp:// in the sidebar.
  services.gvfs.enable = true;

  services.power-profiles-daemon.enable = true;

  services.upower.enable = true;

  # Define a user account. Don't forget to set a password with ‘passwd’.
  users.users.welociraptor = {
    isNormalUser = true;
    extraGroups = [ "wheel" "networkmanager" ];
    shell = pkgs.fish;
    packages = with pkgs; [
      bat
      curl
      ghostty
      git
      herdr
      hyprfm.packages.${pkgs.stdenv.hostPlatform.system}.default
      jetbrains-mono
      libnotify
      noctalia
      nodejs_26
      pam_u2f
      pi-coding-agent
      vim
    ];
  };

  hjem.users.welociraptor = {
    enable = true;

    # Pi's user themes live in <agent-dir>/themes/<name>.json. The agent dir
    # (~/.pi/agent) is not XDG, so this uses the plain files option. Pi only
    # hot-reloads the active theme when it is loaded from that exact path, so
    # the store symlink below is what makes /reload work. Theme name is
    # "tokyo-night"; select it in /settings -> Theme.
    files.".pi/agent/themes/tokyo-night.json" = {
      source = ./pi/themes/tokyo-night.json;
      # The file already exists as a regular file on this machine.
      clobber = true;
    };

    xdg.config.files."ghostty/config.ghostty" = {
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

    # Noctalia reads every *.toml in ~/.config/noctalia/ and merges them, so
    # idle + lock screen settings live here instead of a separate hypridle /
    # hyprlock setup. Note: values written by Noctalia's own Settings UI land in
    # ~/.local/state/noctalia/settings.toml and take priority over this file.
    xdg.config.files."noctalia/idle.toml" = {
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
    # config.toml below. The .luau files stay store symlinks, which means the
    # plugin's hot-reload never fires - edits arrive by rebuilding, like the
    # rest of this configuration.
    xdg.data.files = {
      "noctalia/plugins/pkgvuln/plugin.toml".source = ./noctalia-plugins/pkgvuln/plugin.toml;
      "noctalia/plugins/pkgvuln/widget.luau".source = ./noctalia-plugins/pkgvuln/widget.luau;
      "noctalia/plugins/pkgvuln/panel.luau".source = ./noctalia-plugins/pkgvuln/panel.luau;
      "noctalia/plugins/pkgvuln/translations/en.json".source =
        ./noctalia-plugins/pkgvuln/translations/en.json;
    };

    # Noctalia's own config. `[plugins].enabled` is the declarative half of
    # plugin activation; the shell may write an app-owned override to
    # ~/.local/state/noctalia/settings.toml when a plugin is toggled in the GUI.
    xdg.config.files."noctalia/config.toml" = {
      text = ''
        [bar.default]
        scale =  0.85
        margin_ends = 0
        radius = 0

        # widgets
        widget_spacing = 8
        start = ["session", "launcher", "workspaces"]
        center = []
        end    = ["notifications", "pkgvuln", "battery", "control-center", "clock"]

        # Named instance of the pkgvuln plugin's bar widget.
        [widget.pkgvuln]
        type = "welociraptor/pkgvuln:status"

        [plugins]
        enabled = ["welociraptor/pkgvuln"]
      '';
      # The file already exists as a regular file on this machine.
      clobber = true;
    };

    # Herdr's config. `delivery = "system"` makes the TUI client report
    # "<agent> finished" / "<agent> needs attention" for background agents
    # through notify-send, which Noctalia picks up as the session's
    # org.freedesktop.Notifications owner. Popups are suppressed for the
    # tab you are looking at, so this only fires for work you are not watching.
    xdg.config.files."herdr/config.toml" = {
      text = ''
        onboarding = false

        [keys]
        previous_tab = "alt+shift+tab"
        next_tab = "alt+tab"

        [ui]
        prompt_new_tab_name = false

        # off | herdr | terminal | system. `system` = notify-send -> Noctalia.
        [ui.toast]
        delivery = "system"
        # Wait a moment before notifying, so a pane that flips back to working
        # (or a completion you immediately return to) does not pop up.
        delay_seconds = 1

        [worktrees]
        directory = "~/Repositories/.worktrees"
      '';
      # The file already exists as a regular file on this machine. Herdr writes
      # to it itself (onboarding flag, theme, sound and toast toggles from its
      # settings UI); those writes cannot land on a store symlink, so change
      # such values here instead of in the TUI.
      clobber = true;
    };
  };

  # System-wide packages.
  environment.systemPackages = with pkgs; [
    python315
    sqlite
    trackPackages
    pkgvuln
    pkgvulnReport
  ];

  # Python source for the `track-packages` command above.
  environment.etc."track-packages.py".source = ./track-packages.py;

  # Snapshot installed package versions on every activation and daily, so the
  # database always reflects the current system. Run `track-packages --help`
  # for options.
  #
  # switch-to-configuration unconditionally restarts sysinit-reactivation.target
  # on each `nixos-rebuild switch`/`test` (after /run/current-system has been
  # flipped), which re-runs every unit required by it. That is the supported
  # "on every activation" hook - system.activationScripts would run as root and
  # before the generation switch, and restarting units from it is deprecated.
  # `systemd.user` units cannot be triggered that way; they only start with the
  # user's manager, so this has to be a system unit running as the user.
  systemd.services.track-packages = {
    description = "Record installed Nix package versions to SQLite";
    requiredBy = [ "sysinit-reactivation.target" ];
    serviceConfig = {
      Type = "oneshot";
      # RemainAfterExit keeps the unit active so it can be stopped and re-run
      # when sysinit-reactivation.target is restarted.
      RemainAfterExit = true;
      # The snapshot reads the user's Nix profiles, so it must run as that user.
      User = "welociraptor";
      Group = "users";
      RequiresMountsFor = "/home/welociraptor";
      ExecStart = "${trackPackages}/bin/track-packages --db ${packageVersionsDb}";
    };
  };

  # The timer covers changes that do not produce a new generation (e.g.
  # `nix profile install`, hjem file changes).
  systemd.timers.track-packages = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "daily";
      Persistent = true;
      RandomizedDelaySec = "1h";
    };
  };

  # Vulnerability scan over the snapshot above, plus the nixpkgs version check.
  # Kept in its own unit on purpose: it talks to NVD/OSV/CISA and downloads
  # hundreds of megabytes, so it must not be able to make the snapshot unit
  # fail. Exit code 2 means un-whitelisted findings, which is why the unit is
  # allowed to fail loudly.
  systemd.services.pkgvuln = {
    description = "Match installed Nix packages against vulnerability advisories";
    # A system unit, because track-packages is one: ordering between units in
    # different service managers is ignored. `wants` makes the scan pull in a
    # snapshot instead of merely ordering after a unit that may not be queued.
    wants = [ "track-packages.service" "network-online.target" ];
    after = [ "track-packages.service" "network-online.target" ];
    serviceConfig = {
      Type = "oneshot";
      User = "welociraptor";
      Group = "users";
      RequiresMountsFor = "/home/welociraptor";
      # `run` ends with the nixpkgs version check. `pkgs.path` is this system's
      # own pin, so the comparison is against what the flake actually builds;
      # without --nixpkgs the check would depend on the working directory of the
      # unit. --verify-store-paths is what keeps alternate version lines
      # (boost189, db4, nss_latest) out of the report; it costs one extra
      # evaluation (~75 s) whenever the pin changes, and nothing otherwise.
      # Referring to pkgs.path here puts the nixpkgs source (~490 MB) in the
      # system closure - the same cost as nixpkgs.flake.setNixPath. It is shared
      # by every generation built from the same pin and collected with the
      # oldest one.
      ExecStart = "${pkgvuln}/bin/pkgvuln --db ${packageVersionsDb} run --nvd --verify-store-paths --nixpkgs ${pkgs.path} -w ${./pkgvuln/whitelist.toml}";
      # The first NVD sync parses ~200 MB of gzipped feeds; a revalidation re-
      # applies the cached payload, so a run takes minutes rather than seconds.
      TimeoutStartSec = "1h";
      # 2/3 mean "findings were reported", which is a successful scan. Exit 1 is
      # left failing on purpose: that is a crash.
      SuccessExitStatus = "0 2 3";
    };
  };

  # Daily: NVD's `modified` feed is where newly published CVEs appear, and the
  # ETag revalidation makes the download small. The version check is cached per
  # pin, so only the advisory feeds cost anything.
  systemd.timers.pkgvuln = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "daily";
      Persistent = true;
      RandomizedDelaySec = "1h";
    };
  };

  programs.fish.enable = true;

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

  # Screen lock + idle handling come from Noctalia itself: its lock screen
  # (PAM service "login") plus the idle behaviors in ~/.config/noctalia/idle.toml.
  # No hyprlock/hypridle needed.

  # Yubikey (U2F/FIDO) authentication for sudo and for console/greeter login.
  # NixOS orders this rule before pam_unix, and "sufficient" means "accept the
  # key, or fall through to the next module": touching the key authenticates
  # without a password, while the account password keeps working. So neither a
  # lost key nor an unregistered mapping can lock you out. Use
  # control = "required" instead for touch + password (ordered key first, then
  # password).
  #
  # "login" is the stack greetd substacks (services.greetd -> PAM service
  # "greetd" -> "login"), that the getty consoles use, and that Noctalia's lock
  # screen authenticates against (hardcoded in its lock_screen.cpp), so all
  # three accept the key. tuigreet renders the cue prompt itself; Noctalia's own
  # PAM conversation discards PAM_TEXT_INFO, so there is no visible cue there
  # and the touch is the only feedback. Enabled per-service rather than via
  # security.pam.u2f.enable so su, polkit and the other PAM services keep their
  # password-only stacks.
  security.pam.services = {
    sudo.u2f.enable = true;
    login.u2f.enable = true;
  };
  security.pam.u2f = {
    control = "sufficient";
    settings = {
      # Remind the user to touch the key; otherwise pam_u2f waits silently.
      cue = true;
      cue_prompt = "Touch your Yubikey to authenticate";
    };
  };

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

  programs.firefox = {
    enable = true;

    # Firefox renders through freetype, which links brotli 1.2.0 - the decoder
    # with CVE-2026-111497 (CISA KEV, 9.8). Overriding brotli would force a
    # from-source firefox build here, so the reachable path is closed instead:
    # downloadable fonts are how web content feeds attacker-controlled bytes to
    # that decoder (WOFF2 is brotli-compressed). Verified against the 159
    # omni.ja: gfx.downloadable_fonts.enabled is the only such pref, there is no
    # woff2-only switch. Trade-off: sites relying on webfonts fall back to
    # system fonts until nixpkgs ships brotli 1.2.1.
    preferences."gfx.downloadable_fonts.enabled" = false;

    # "default" rather than the module's "locked", so this can be flipped back
    # in about:config without a rebuild once the brotli fix lands.
    preferencesStatus = "default";
  };

  # Some programs need SUID wrappers, can be configured further or are
  # started in user sessions.
  # programs.mtr.enable = true;
  # programs.gnupg.agent = {
  #   enable = true;
  #   enableSSHSupport = true;
  # };

  # Enable the OpenSSH daemon.
  # services.openssh.enable = true;

  # Open ports in the firewall.
  # networking.firewall.allowedTCPPorts = [ ... ];
  # networking.firewall.allowedUDPPorts = [ ... ];
  # Or disable the firewall altogether.
  # networking.firewall.enable = false;

  # Copy the NixOS configuration file and link it from the resulting system
  # (/run/current-system/configuration.nix). This is useful in case you
  # accidentally delete configuration.nix.
  # system.copySystemConfiguration = true;

  # This option defines the first version of NixOS you have installed on this particular machine,
  # and is used to maintain compatibility with application data (e.g. databases) created on older NixOS versions.
  #
  # Most users should NEVER change this value after the initial install, for any reason,
  # even if you've upgraded your system to a new NixOS release.
  #
  # This value does NOT affect the Nixpkgs version your packages and OS are pulled from,
  # so changing it will NOT upgrade your system - see https://nixos.org/manual/nixos/stable/#sec-upgrading for how
  # to actually do that.
  #
  # This value being lower than the current NixOS release does NOT mean your system is
  # out of date, out of support, or vulnerable.
  #
  # Do NOT change this value unless you have manually inspected all the changes it would make to your configuration,
  # and migrated your data accordingly.
  #
  # For more information, see `man configuration.nix` or https://nixos.org/manual/nixos/stable/options#opt-system.stateVersion .
  system.stateVersion = "26.05"; # Did you read the comment?

}

