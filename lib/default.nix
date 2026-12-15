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
        inherit id version;
        inherit slotGiB swapGiB;
      })
    ];
  };
  inherit (machine) pkgs;
  release = "${id}_${version}";
  installer = import ./installer.nix {
    inherit nixpkgs machine release;
    inherit layout swapGiB;
  };
  payload = import ./payload.nix {
    inherit installer;
    inherit pkgs release slotGiB;
    inherit (machine) config;
  };
  sign = import ./sign.nix {
    inherit pkgs release;
    inherit payload layout;
  };
  layout = import ./layout.nix { inherit pkgs release slotGiB; };
  assemble = import ./assemble.nix {
    inherit pkgs release;
    inherit slotGiB layout;
  };
  install = import ./install.nix { inherit pkgs assemble swapGiB; };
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
