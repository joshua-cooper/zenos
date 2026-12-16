{ nixpkgs }:
{
  id,
  version,
  modules,
  swapGiB ? 4,
  slotGiB ? 12,
}:
let
  inherit (nixpkgs.lib) assertMsg;
  release = "${id}_${version}";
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
  disk = import ./assemble.nix {
    inherit pkgs release;
    inherit layout swapGiB;
  };
in
assert assertMsg (builtins.isString id && builtins.match "[a-z][a-z0-9-]*" id != null)
  "mkImage id must start with a lowercase letter and contain only lowercase letters, digits and hyphens";
assert assertMsg (
  builtins.isString version && builtins.match "[0-9]+(\\.[0-9]+)*" version != null
) "mkImage version must be a numeric string such as \"1\" or \"1.2\"";
assert assertMsg (
  builtins.stringLength "${release}_verity_sig" <= 36
) "The GPT label \"${release}_verity_sig\" exceeds 36 characters. Shorten id or version.";
assert assertMsg (
  builtins.isInt swapGiB && swapGiB > 0 && swapGiB <= 99999
) "swapGiB must be an integer from 1 to 99999";
assert assertMsg (builtins.isInt slotGiB && slotGiB > 0) "slotGiB must be a positive integer";
pkgs.symlinkJoin {
  name = "${id}-${version}";
  paths = [
    sign
    disk.assemble
    disk.install
  ];
  passthru = {
    inherit machine payload sign;
    yubikey = import ./yubikey.nix { inherit pkgs sign; };
    inherit (disk) assemble install;
  };
}
