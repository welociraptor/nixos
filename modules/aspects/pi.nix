{
  flake.modules.nixos.pi = { pkgs, ... }: {
    users.users.welociraptor.packages = [ pkgs.pi-coding-agent ];

    # Pi's user themes live in <agent-dir>/themes/<name>.json. The agent dir
    # (~/.pi/agent) is not XDG, so this uses the plain files option. Pi only
    # hot-reloads the active theme when it is loaded from that exact path, so
    # the store symlink below is what makes /reload work. Theme name is
    # "tokyo-night"; select it in /settings -> Theme.
    hjem.users.welociraptor.files.".pi/agent/themes/tokyo-night.json" = {
      source = ../../pi/themes/tokyo-night.json;
      # The file already exists as a regular file on this machine.
      clobber = true;
    };
  };
}