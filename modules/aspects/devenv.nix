{
  # devenv evaluates a project's devenv.nix/devenv.yaml. Upstream's NixOS
  # installation is the package itself, not a NixOS module, so there is nothing
  # else to enable for the CLI.
  #
  # direnv is what makes a checked-in `.envrc` (`use devenv`) activate the
  # environment on cd instead of requiring `devenv shell`. nix-direnv caches
  # that evaluation, so returning to a project does not rebuild it every prompt.
  flake.modules.nixos.devenv =
    { pkgs, ... }:
    {
      users.users.welociraptor.packages = [ pkgs.devenv ];

      programs.direnv = {
        enable = true;
        nix-direnv.enable = true;
      };
    };
}
