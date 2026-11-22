{
  # `omnigraph-studio/_package.nix` is underscore-prefixed because import-tree
  # only collects flake-parts modules, and a callPackage file is not one.
  perSystem =
    { pkgs, ... }:
    {
      packages.omnigraph-studio = pkgs.callPackage ./omnigraph-studio/_package.nix { };
    };

  flake.modules.nixos.omnigraph-studio =
    { pkgs, ... }:
    {
      users.users.welociraptor.packages = [ (pkgs.callPackage ./omnigraph-studio/_package.nix { }) ];

      # `omnigraph studio` runs the Exec of whichever desktop entry xdg-mime
      # names for the scheme, and refuses with `studio_unavailable` when none
      # does.
      xdg.mime.defaultApplications."x-scheme-handler/omnigraph-studio" =
        "omnigraph-studio.desktop";
    };
}