{
  description = "ZenOS";
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { nixpkgs, ... }:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};
      mkImage = import ./lib { inherit nixpkgs; };
      laptop = mkImage {
        id = "zenos";
        version = "10";
        swapGiB = 128;
        modules = [
          ./os/recovery.nix
          ./os/desktop.nix
          ./os/security.nix
          ./os/usb.nix
          ./os/containers.nix
          ./os/framework.nix
          ./os/signing.nix
          ./os/passwords.nix
        ];
      };
    in
    {
      lib = { inherit mkImage; };
      formatter.${system} = pkgs.nixfmt;
      checks.${system}.usr = import ./tests/usr.nix { inherit pkgs; };
      packages.${system} = {
        default = laptop;
        inherit (laptop.payload) update;
        inherit (laptop)
          sign
          assemble
          install
          yubikey
          ;
      }
      // import ./tests { inherit pkgs mkImage laptop; };
    };
}
