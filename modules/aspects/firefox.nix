{
  flake.modules.nixos.firefox = {
    programs.firefox = {
      enable = true;

      # Extensions are installed from AMO by URL rather than from a pinned
      # overlay (nix-community/firefox-addons is an extra flake input that only
      # mirrors upstream releases anyway). The XPIs are Mozilla-signed and are
      # the same ones Firefox would fetch and update on its own; the only change
      # is that the install is declared here. "normal_installed" keeps them
      # removable in about:addons, matching preferencesStatus = "default".
      policies.ExtensionSettings = {
        "uBlock0@raymondhill.net" = {
          installation_mode = "normal_installed";
          install_url = "https://addons.mozilla.org/firefox/downloads/latest/ublock-origin/latest.xpi";
        };
        "{446900e4-71c2-419f-a6a7-df9c091e268b}" = {
          installation_mode = "normal_installed";
          install_url = "https://addons.mozilla.org/firefox/downloads/latest/bitwarden-password-manager/latest.xpi";
        };
      };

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
