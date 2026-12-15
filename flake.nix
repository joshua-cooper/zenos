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
          ./os/containers.nix
          ./os/framework.nix
        ];
      };
      testImage =
        version:
        mkImage {
          id = "zen";
          slotGiB = 1;
          inherit version;
          modules = [
            ./tests/guest.nix
          ]
          ++ nixpkgs.lib.optional (version == "2") (import ./tests/install.nix guest.install)
          ++ nixpkgs.lib.optional (version == "3") ./tests/containers.nix;
        };
      guest = testImage "1";
      next = testImage "2";
    in
    {
      lib = { inherit mkImage; };
      packages.${system} = {
        default = laptop.payload;
        signLaptop = laptop.sign;
        assembleLaptop = laptop.assemble;
        install = laptop.install;
        vm = import ./tests/vm.nix {
          inherit pkgs;
          image = laptop;
        };
        guest = guest.toplevel;
        smoke = import ./tests/smoke.nix {
          inherit pkgs guest next;
          third = testImage "3";
        };
        payload = guest.payload;
        sign = guest.sign;
        signNext = next.sign;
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
