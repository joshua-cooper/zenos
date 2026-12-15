{ nixpkgs }:
{
  id,
  version,
  modules,
  swapGiB ? 4,
  slotGiB ? 12,
}:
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
in
{
  inherit machine payload;
  assemble = import ./assemble.nix {
    inherit id version slotGiB;
    inherit (machine) pkgs;
  };
  sign = import ./sign.nix {
    inherit payload id version;
    inherit (machine) pkgs config;
  };
  inherit (machine.config.system.build) toplevel initialRamdisk;
}
