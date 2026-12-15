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
        version = "1";
        swapGiB = 128;
        modules = [
          ./os/desktop.nix
          ./os/framework.nix
        ];
      };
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
        default = laptop.payload;
        signLaptop = laptop.sign;
        assembleLaptop = laptop.assemble;
        guest = guest.toplevel;
        smoke = import ./tests/smoke.nix { inherit pkgs guest; };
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
