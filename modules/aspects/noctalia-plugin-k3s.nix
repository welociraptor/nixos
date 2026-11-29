{
  # Desktop-only half of the k3s Noctalia widget. The shared `noctalia` aspect
  # owns the bar config and reads `programs.noctalia.k3sWidget.enable`; this
  # aspect turns that on, installs the plugin, and grants the narrow polkit
  # permission its start/stop buttons need.
  #
  # Keeping it in its own aspect rather than a hostname test inside `noctalia`
  # is what makes it portable: a host opts in by importing this, and a host
  # that does not (laptop-31) gets neither the widget nor the rule. It expects
  # `aspects.noctalia` and `aspects.k3s` on the same host.
  flake.modules.nixos.noctalia-plugin-k3s =
    { ... }:
    {
      programs.noctalia.k3sWidget.enable = true;

      # Noctalia discovers plugins in its data dir; the directory stays a store
      # symlink, so edits arrive by rebuilding (the same hot-reload caveat as
      # pkgvuln).
      hjem.users.welociraptor.xdg.data.files."noctalia/plugins/k3s" = {
        source = ./noctalia/plugins/k3s;
        clobber = true;
      };

      # The widget starts and stops the unit over the system bus. systemd's
      # manage-units action is auth_admin by default, so without this every
      # click would raise a polkit password dialog. Scope the grant to this one
      # unit and this user; manage-unit-files is not granted, so the unit still
      # cannot be enabled behind the on-demand policy. The k3s group is already
      # root-equivalent inside the cluster; this adds host-level start/stop for
      # one unit, not general systemd administration.
      security.polkit.extraConfig = ''
        polkit.addRule(function(action, subject) {
          if (action.id == "org.freedesktop.systemd1.manage-units" &&
              action.lookup("unit") == "k3s.service" &&
              subject.user == "welociraptor") {
            return polkit.Result.YES;
          }
        });
      '';
    };
}
