{
  # nono is a kernel-enforced sandbox for AI agents and the tools they run.
  # On Linux it enforces filesystem/network capabilities with Landlock, which
  # NixOS enables in the kernel and the hosts already expose in
  # /sys/kernel/security/lsm. It is an unprivileged, per-command wrapper
  # (`nono run --allow . -- <command>`, `nono shell --allow .`), so there is no
  # service or NixOS option to enable: the nixpkgs package plus the profile
  # below are the whole installation, and `nono` ships the shell completions.
  #
  # Profiles are scaffolding, not configuration: `nono profile init` and
  # `nono pull` write JSON under ~/.config/nono/profiles, `nono pull` also
  # installs packs under ~/.config/nono/packages, and nono stores trust/audit
  # state in $XDG_STATE_HOME. Leave that tree user-owned instead of declaring
  # it with hjem, otherwise nono cannot persist what it creates.
  #
  # Only `pi-nixos`, the profile this machine actually launched pi with, is
  # declared. Pulling the registry pack (`nono pull nolabs-ai/pi`) is optional:
  # it adds the in-agent denial-diagnostic extension, not more policy.
  #
  # NixOS note: a bare `--allow .` run grants only the paths nono resolves for
  # system files, and the wrapped binary is a symlink into the store, so such a
  # run needs a read grant on /nix/store or it exits 127 ("the executable ...
  # but its directory is not readable inside the sandbox"):
  #
  #   nono run --allow . --read /nix/store -- pi
  #
  # The pi-nixos profile declared below avoids both the flag and that warning:
  # its nix_runtime group grants the store read-only (the store is
  # world-readable on the host already), and the profile is what pi should be
  # launched with on these hosts:
  #
  #   nono run --profile pi-nixos --allow-cwd -- pi
  flake.modules.nixos.nono = { pkgs, ... }: {
    users.users.welociraptor.packages = [ pkgs.nono ];

    # A local profile resolved by name (`--profile pi-nixos`) without pulling
    # the registry pack. nono reads $XDG_CONFIG_HOME/nono/profiles and treats
    # the directory as user-owned: profile drafts and promoted profiles land
    # next to this file, so only this one file is declared.
    hjem.users.welociraptor.xdg.config.files."nono/profiles/pi-nixos.jsonc" = {
      source = ./nono/profiles/pi-nixos.jsonc;
      # Stays a store symlink, so edit the profile here, not in ~/.config.
      clobber = true;
    };
  };
}
