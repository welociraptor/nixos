{
  flake.modules.nixos.nix = {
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
  };
}
