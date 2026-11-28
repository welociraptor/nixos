{
  flake.modules.nixos.nix =
    { config, pkgs, ... }:
    let
      user = "welociraptor";
    in
    {
      nix.settings.experimental-features = [
        "nix-command"
        "flakes"
      ];

      # Nothing collects the store by default: every rebuild keeps the previous
      # generation's closure alive, so it only ever grows. A weekly sweep after
      # two weeks of rollback history bounds it without touching recent
      # generations.
      nix.gc = {
        automatic = true;
        dates = "weekly";
        randomizedDelaySec = "1h";
        options = "--delete-older-than 14d";
      };

      # Deploy the latest main commit from the public GitHub repository. CI
      # advances flake.lock; this only rebuilds from whatever is committed.
      # Three times a day, after the Sunday CI window, avoids hourly
      # bootloader/activation churn while still surfacing a bad bump the same
      # day. Nix caches the evaluation/build when main has not moved.
      system.autoUpgrade = {
        enable = true;
        flake = "github:welociraptor/nixos#${config.networking.hostName}";
        # --upgrade is a no-op for flakes and only produces a warning.
        upgrade = false;
        dates = "*-*-* 07,13,19:17";
        randomizedDelaySec = "10m";
        persistent = true;
        allowReboot = false;
        operation =
          if config.networking.hostName == "laptop-31" then "boot" else "switch";
      };

      # nixos-upgrade.service has no alerting of its own. OnFailure starts this
      # unit, which notifies the logged-in user over the session bus and always
      # leaves a journal entry for the case where no session is available.
      systemd.services.nixos-upgrade.unitConfig.OnFailure = "nixos-upgrade-alert.service";
      systemd.services.nixos-upgrade-alert = {
        description = "Notify that the automatic NixOS upgrade failed";
        serviceConfig = {
          Type = "oneshot";
          User = user;
        };
        script = ''
          uid="$(${pkgs.coreutils}/bin/id -u)"
          export XDG_RUNTIME_DIR="/run/user/$uid"
          export DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$uid/bus"

          ${pkgs.libnotify}/bin/notify-send \
            --urgency=critical \
            --app-name=NixOS \
            "NixOS upgrade failed" \
            "The automatic upgrade failed; see journalctl -u nixos-upgrade" || true

          echo "nixos-upgrade failed; see journalctl -u nixos-upgrade" >&2
        '';
      };
    };
}