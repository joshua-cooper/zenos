{
  description = "ZenOS";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { nixpkgs, ... }:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};
    in
    {
      packages.${system}.tools = pkgs.buildEnv {
        name = "image-tools";
        paths = with pkgs; [
          systemdUkify
          cryptsetup
          erofs-utils
          dosfstools
          mtools
          openssl
          sbsigntool
          jq
          qemu_kvm
          swtpm
          nixfmt
        ];
      };
    };
}
