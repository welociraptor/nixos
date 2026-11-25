{
  # `omnigraph/_package.nix` is underscore-prefixed because import-tree only
  # collects flake-parts modules, and a callPackage file is not one. The package
  # is exposed both here, for `nix profile install` and `nix run`, and in the
  # host module below.
  perSystem =
    { pkgs, ... }:
    {
      packages.omnigraph = pkgs.callPackage ./omnigraph/_package.nix { };
    };

  flake.modules.nixos.omnigraph =
    { pkgs, ... }:
    {
      # Nothing else to configure: the CLI and omnigraph-server are addressed
      # per invocation with --target, and their operator state lives in
      # ~/.omnigraph, which they create themselves. `omnigraph-cluster` runs the
      # host's server on this binary.
      users.users.welociraptor.packages = [ (pkgs.callPackage ./omnigraph/_package.nix { }) ];
    };
}
