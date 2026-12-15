{
  description = "ZenOS";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { nixpkgs, ... }:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};
      mkImage = import ./lib { inherit nixpkgs; };
      guest = mkImage {
        id = "zen";
        slotGiB = 1;
        version = "1";
        modules = [ ./tests/guest.nix ];
      };
    in
    {
      lib = { inherit mkImage; };
      packages.${system} = {
        guest = guest.toplevel;
        payload = guest.payload;
        sign = guest.sign;
        assemble = guest.assemble;
        firmware = pkgs.OVMFFull.fd;
        initrd = guest.initialRamdisk;
        tools = pkgs.buildEnv {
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
            python3Packages.virt-firmware
            nixfmt
          ];
        };
      };
    };
}
