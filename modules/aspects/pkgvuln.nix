{
  inputs,
  ...
}:
{
  flake.modules.nixos.pkgvuln =
    { config, pkgs, ... }:
    let
      # The flake input supplies the application; the units below own scheduling,
      # the user, the database path and this machine's whitelist.
      pkgvulnPackage = inputs.pkgvuln.packages.${pkgs.stdenv.hostPlatform.system}.default;

      user = "welociraptor";
      home = config.users.users.${user}.home;

      # Both units below write the same SQLite database. The path is passed
      # explicitly: a system unit has no XDG_DATA_HOME, so without it the scripts
      # would fall back to $HOME/.local/share anyway, but a unit running as root
      # would silently invent a second database under /root.
      packageVersionsDb = "${home}/.local/share/package-versions/packages.db";

      # Machine-readable report for the Noctalia widget. It reuses the whitelist the
      # systemd unit passes, so the widget cannot disagree with the unit about what
      # is a finding, and the plugin needs no store paths of its own. Exit 0/2/3 all
      # mean "a report was produced" (clean / findings / whitelisted only); anything
      # else is a failure the widget shows instead of a stale number.
      pkgvulnReport = pkgs.writeShellScriptBin "pkgvuln-report" ''
        ${pkgvulnPackage}/bin/pkgvuln report --json -w ${./pkgvuln/whitelist.toml} "$@"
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

      # Snapshot installed package versions on every activation, so the database
      # reflects the current system. The daily snapshot is pulled in by the scan
      # unit (the `wants` below) rather than by a timer of its own: a timer that
      # snapshots without scanning leaves the newest snapshot with no matches, and
      # `report` - which the widget polls - always reads the newest snapshot. That
      # false "clean" is worse than a slightly stale snapshot, so every snapshot
      # is re-matched immediately (see ExecStartPost).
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
        before = [ "sysinit-reactivation.target" ];
        # RequiresMountsFor belongs in [Unit]; declared under serviceConfig it
        # lands in [Service] and systemd ignores it with a warning.
        unitConfig.RequiresMountsFor = home;
        serviceConfig = {
          Type = "oneshot";
          # Do NOT set RemainAfterExit here. A RemainAfterExit unit stays active
          # after its main process exits, so a timer that triggers it sees the
          # unit as still running: it fires once and then sits in the `running`
          # substate with no next elapse, never triggering again. The reactivation
          # target does not need it either: an inactive oneshot is started anew
          # when sysinit-reactivation.target is restarted.
          # The snapshot reads the user's Nix profiles, so it must run as that user.
          User = user;
          Group = "users";
          ExecStart = "${pkgvulnPackage}/bin/pkgvuln snapshot --db ${packageVersionsDb}";
          # `report` (and the widget) reads the newest snapshot, so a snapshot
          # without a scan behind it looks like a clean system. Match the fresh
          # snapshot against the advisories already in the database. This is a
          # local, sub-second operation: no feeds and no nixpkgs evaluation. The
          # daily `run` still refreshes the feeds and the version check. The `-`
          # prefix keeps a matcher failure from failing the snapshot unit.
          ExecStartPost = "-${pkgvulnPackage}/bin/pkgvuln --db ${packageVersionsDb} scan --offline";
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
        wants = [
          "pkgvuln-snapshot.service"
          "network-online.target"
        ];
        after = [
          "pkgvuln-snapshot.service"
          "network-online.target"
        ];
        unitConfig.RequiresMountsFor = home;
        serviceConfig = {
          Type = "oneshot";
          User = user;
          Group = "users";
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
          ExecStart = "${pkgvulnPackage}/bin/pkgvuln --db ${packageVersionsDb} run --nvd --verify-store-paths --nixpkgs ${pkgs.path} -w ${./pkgvuln/whitelist.toml}";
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
      # pin, so only the advisory feeds cost anything. This is also the daily
      # snapshot trigger: `wants` above pulls in pkgvuln-snapshot first, and the
      # snapshot re-matches itself against the cached advisories.
      systemd.timers.pkgvuln = {
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnCalendar = "daily";
          Persistent = true;
          RandomizedDelaySec = "1h";
        };
      };
    };
}
