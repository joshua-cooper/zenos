{ nixpkgs }:
{
  id,
  version,
  modules,
  swapGiB ? 4,
}:
let
  system = "x86_64-linux";
  machine = nixpkgs.lib.nixosSystem {
    inherit system;
    modules = modules ++ [
      (import ./boot.nix { inherit id version swapGiB; })
    ];
  };
in
{
  inherit machine;
  inherit (machine.config.system.build) toplevel initialRamdisk;
}
