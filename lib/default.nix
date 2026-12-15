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
  system = "x86_64-linux";
  machine = nixpkgs.lib.nixosSystem {
    inherit system;
    modules = modules ++ [
      (import ./boot.nix { inherit id version swapGiB; })
    ];
  };
  payload = import ./payload.nix {
    inherit id version;
    inherit (machine) pkgs config;
  };
  assemble = import ./assemble.nix {
    inherit id version slotGiB;
    inherit (machine) pkgs;
  };
in
{
  inherit machine payload assemble;
  install = import ./install.nix {
    inherit assemble swapGiB;
    inherit (machine) pkgs;
  };
  sign = import ./sign.nix {
    inherit payload id version;
    inherit (machine) pkgs config;
  };
  inherit (machine.config.system.build) toplevel initialRamdisk;
}
