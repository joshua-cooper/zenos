{ nixpkgs }:
{
  id,
  version,
  modules,
  swapGiB ? 4,
  slotGiB ? 12,
}:
assert builtins.match "[a-z][a-z0-9-]*" id != null;
assert builtins.match "[0-9]+(\\.[0-9]+)*" version != null;
assert builtins.stringLength "${id}_${version}_verity_sig" <= 36;
assert builtins.isInt swapGiB && swapGiB > 0 && swapGiB <= 99999;
assert builtins.isInt slotGiB && slotGiB > 0;
let
  machine = nixpkgs.lib.nixosSystem {
    system = "x86_64-linux";
    modules = modules ++ [
      (import ./boot.nix {
        inherit id version swapGiB;
        inherit (layout) sizes;
      })
    ];
  };
  inherit (machine) pkgs;
  release = "${id}_${version}";
  layout = import ./layout.nix { inherit pkgs release slotGiB; };
  installer = import ./installer.nix {
    inherit nixpkgs machine release;
    inherit layout swapGiB;
  };
  payload = import ./payload.nix {
    inherit pkgs release installer;
    inherit (layout) sizes;
    inherit (machine) config;
  };
  sign = import ./sign.nix {
    inherit pkgs release;
    inherit payload layout;
  };
  assemble = import ./assemble.nix { inherit pkgs release layout; };
  install = import ./install.nix {
    inherit pkgs assemble swapGiB;
    inherit (layout) sizes;
  };
in
pkgs.symlinkJoin {
  name = "${id}-${version}";
  paths = [
    sign
    assemble
    install
  ];
  passthru = {
    inherit machine payload;
    inherit sign assemble install;
  };
}
