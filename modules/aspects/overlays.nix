{
  flake.modules.nixos.overlays = {
    # brotli 1.2.0's decoder has CVE-2026-111497 (CISA KEV, 9.8), reachable here
    # through freetype (WOFF2 web fonts) and curl (br content encoding). It is
    # deliberately NOT overridden: brotli's hash feeds freetype, curl, gtk4,
    # qtbase and nodejs, so the overlay forces firefox-unwrapped to be compiled
    # from source - an unreliable multi-hour build on 4 cores and 7 GB of RAM.
    # nixpkgs master already ships 1.2.1, so the fix arrives through the binary
    # cache once nixos-unstable picks it up.
    #
    # What the overlay can afford to do is move pi-coding-agent off nodejs-24.
    # pi-coding-agent is a leaf, and the only thing pulling pkgs.nodejs
    # (24.21.0), which vendors brotli 1.2.0 - the same CVE. `nodejs` is an
    # argument of buildNpmPackage rather than of the package, so the npm
    # builder has to be swapped instead of calling .override on the package.
    # Build it on the nodejs_26 that is already in the user profile: one
    # derivation rebuilds and nodejs-24 leaves the closure.
    nixpkgs.overlays = [
      (final: prev: {
        pi-coding-agent =
          final.callPackage "${final.path}/pkgs/by-name/pi/pi-coding-agent/package.nix" {
            buildNpmPackage = final.buildNpmPackage.override {
              nodejs = final.nodejs_26;
            };
          };
      })
    ];
  };
}