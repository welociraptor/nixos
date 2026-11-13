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
    };
  };
}
