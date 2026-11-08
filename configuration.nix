# Edit this configuration file to define what should be installed on
# your system. Help is available in the configuration.nix(5) man page, on
# https://search.nixos.org/options and in the NixOS manual (`nixos-help`).

{
  config,
  lib,
  pkgs,
  hyprfm,
  pkgvuln,
  ...
}:

let
  # The flake input supplies the application; the units below own scheduling,
  # the user, the database path and this machine's whitelist.
  pkgvulnPackage = pkgvuln.packages.${pkgs.stdenv.hostPlatform.system}.default;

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
    ${pkgvulnPackage}/bin/pkgvuln report --json -w ${./pkgvuln-whitelist.toml} "$@"
    status=$?
    case "$status" in
      0|2|3) exit 0 ;;
      *) exit "$status" ;;
    esac
  '';
in
{

  # System-wide packages.
  environment.systemPackages = with pkgs; [
    python315
    sqlite
    pkgvulnPackage
    pkgvulnReport
  ];

  # Snapshot installed package versions on every activation and daily, so the
  # database always reflects the current system. Run `pkgvuln snapshot --help`
  # for options.
  #
  # switch-to-configuration unconditionally restarts sysinit-reactivation.target
  # on each `nixos-rebuild switch`/`test` (after /run/current-system has been
  # flipped), which re-runs every unit required by it. That is the supported
  # "on every activation" hook - system.activationScripts would run as root and
  # before the generation switch, and restarting units from it is deprecated.
  # `systemd.user` units cannot be triggered that way; they only start with the
  # user's manager, so this has to be a system unit running as the user.
  systemd.services.pkgvuln-snapshot = {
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
      ExecStart = "${pkgvulnPackage}/bin/pkgvuln snapshot --db ${packageVersionsDb}";
    };
  };

  # The timer covers changes that do not produce a new generation (e.g.
  # `nix profile install`, hjem file changes).
  systemd.timers.pkgvuln-snapshot = {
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
    # A system unit, because pkgvuln-snapshot is one: ordering between units in
    # different service managers is ignored. `wants` makes the scan pull in a
    # snapshot instead of merely ordering after a unit that may not be queued.
    wants = [ "pkgvuln-snapshot.service" "network-online.target" ];
    after = [ "pkgvuln-snapshot.service" "network-online.target" ];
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
      ExecStart = "${pkgvulnPackage}/bin/pkgvuln --db ${packageVersionsDb} run --nvd --verify-store-paths --nixpkgs ${pkgs.path} -w ${./pkgvuln-whitelist.toml}";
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

