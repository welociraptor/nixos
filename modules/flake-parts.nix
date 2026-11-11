{
  inputs,
  ...
}:
{
  # Provides the flake.modules.<class>.<name> option, which every aspect in this
  # tree uses to publish modules without instantiating them.
  imports = [ inputs.flake-parts.flakeModules.modules ];

  systems = [ "x86_64-linux" ];

  perSystem =
    { pkgs, ... }:
    {
      formatter = pkgs.nixfmt-tree;
    };
}
