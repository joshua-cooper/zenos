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
  payload = import ./payload.nix {
    inherit id version;
    inherit (machine) pkgs config;
  };
in
{
  inherit machine payload;
  sign = import ./sign.nix {
    inherit payload id version;
    inherit (machine) pkgs config;
  };
  inherit (machine.config.system.build) toplevel initialRamdisk;
}
