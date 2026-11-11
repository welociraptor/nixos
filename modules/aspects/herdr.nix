{
  flake.modules.nixos.herdr = { pkgs, ... }: {
    users.users.welociraptor.packages = with pkgs; [
      herdr
      wl-clipboard
    ];

    # Herdr's config. `delivery = "system"` makes the TUI client report
    # "<agent> finished" / "<agent> needs attention" for background agents
    # through notify-send, which Noctalia picks up as the session's
    # org.freedesktop.Notifications owner. Popups are suppressed for the
    # tab you are looking at, so this only fires for work you are not watching.
    hjem.users.welociraptor.xdg.config.files."herdr/config.toml" = {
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
}
