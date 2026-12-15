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
assert builtins.isInt swapGiB && swapGiB > 0;
assert builtins.isInt slotGiB && slotGiB > 0;
let
  machine = nixpkgs.lib.nixosSystem {
    system = "x86_64-linux";
    modules = modules ++ [
      (import ./boot.nix { inherit id version swapGiB; })
    ];
  };
  inherit (machine) pkgs config;
  payload = import ./payload.nix {
    inherit
      pkgs
      config
      id
      version
      ;
  };
  sign = import ./sign.nix {
    inherit
      pkgs
      config
      payload
      id
      version
      ;
  };
  assemble = import ./assemble.nix {
    inherit
      pkgs
      id
      version
      slotGiB
      ;
  };
  install = import ./install.nix {
    inherit pkgs assemble swapGiB;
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
    inherit
      machine
      payload
      sign
      assemble
      install
      ;
  };
}
