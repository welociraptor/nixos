# NixOS configuration

Flake-parts and import-tree, organised as a dendritic tree: every aspect
publishes a NixOS module, and the host decides which aspects it borrows.

## Layout

```
flake.nix                         inputs and the import-tree entry point
modules/
  flake-parts.nix                 flake-wide settings (systems, formatter)
  hosts/
    laptop-31.nix                 host facts, stateVersion, aspect imports
    _laptop-31/hardware.nix       generated hardware scan
    desktop-74.nix                host facts, stateVersion, aspect imports
    _desktop-74/hardware.nix      generated hardware scan
  aspects/
    <name>.nix                    a feature, published as flake.modules.nixos.<name>
    <name>/...                    data files owned by that feature
```

Each `modules/hosts/<host>.nix` is one machine. It imports the aspects it
wants from `config.flake.modules.nixos` and builds
`nixosConfigurations.<host>`. `nixos-generate-config` output lives in
`hosts/_<host>/`; underscore-prefixed paths are skipped by import-tree
because the scan is a plain NixOS module, not a flake-parts module. The hosts
currently defined are `laptop-31` and `desktop-74`.

Aspect data lives next to the aspect that uses it, for example
`aspects/pkgvuln/whitelist.toml` or `aspects/noctalia/plugins/pkgvuln/`.
User-owned files are declared with hjem from within the relevant aspect.

## Adding an aspect

1. Create `modules/aspects/foo.nix` defining
   `flake.modules.nixos.foo = { ... };`.
2. Import `aspects.foo` in the host module(s) that should use it, for
   example `modules/hosts/desktop-74.nix`.
3. Put any data files under `modules/aspects/foo/`.

## Adding a host

1. Run `nixos-generate-config` on the new machine and put its hardware scan at
   `modules/hosts/_<host>/hardware.nix`. The underscore keeps it out of
   import-tree; each host can have its own `_<host>` directory.
2. Create `modules/hosts/<host>.nix`, modelled on `laptop-31.nix`: define
   `flake.modules.nixos.host-<host>` with the aspect imports, the generated
   hardware module, the host's identity and locale, and its own
   `system.stateVersion`.
3. Export
   `flake.nixosConfigurations.<host> = inputs.nixpkgs.lib.nixosSystem { modules = [ aspects.host-<host> ]; };`.
4. Rebuild with `sudo nixos-rebuild switch --flake .#<host>`.

## Commands

```sh
nix fmt
nix flake check
sudo nixos-rebuild switch --flake .#laptop-31
sudo nixos-rebuild switch --flake .#desktop-74
```