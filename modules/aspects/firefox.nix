{
  flake.modules.nixos.firefox = {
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
  };
}
