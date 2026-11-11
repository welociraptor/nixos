{
  flake.modules.nixos.security = { pkgs, ... }: {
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

    # Userspace FIDO2 access
    services.udev.packages = [ pkgs.yubikey-personalization ];
    users.users.welociraptor.packages = [ pkgs.pam_u2f ];
  };
}
