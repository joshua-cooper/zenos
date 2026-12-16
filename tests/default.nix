{
  pkgs,
  mkImage,
  laptop,
}:
let
  build =
    version: modules:
    mkImage {
      id = "zen";
      slotGiB = 1;
      inherit version;
      modules = [ ./guest.nix ] ++ modules;
    };
  first = build "1" [ ./recovery.nix ];
  second = build "2" [ (import ./install.nix first.install) ];
  third = build "3" [ ./containers.nix ];
in
{
  vm = import ./vm.nix {
    inherit pkgs;
    image = laptop;
  };
  smoke = pkgs.writeShellApplication {
    name = "smoke";
    runtimeInputs = with pkgs; [
      coreutils
      diffutils
      openssl
      systemdUkify
      sbsigntool
      python3
      python3Packages.virt-firmware
      util-linux
      jq
      mtools
      qemu_kvm
      swtpm
      softhsm
      gnugrep
      e2fsprogs
      second.assemble
    ];
    runtimeEnv = {
      tests = ./.;
      OPENSSL_MODULES = "${pkgs.pkcs11-provider}/lib/ossl-modules";
      PKCS11_PROVIDER_MODULE = "${pkgs.softhsm}/lib/softhsm/libsofthsm2.so";
      generateKeys = ../lib/keys.sh;
      firmware = "${pkgs.OVMFFull.fd}/FV";
      signFirst = pkgs.lib.getExe first.sign;
      signSecond = pkgs.lib.getExe second.sign;
      signThird = pkgs.lib.getExe third.sign;
    };
    text = builtins.readFile ./smoke.sh;
  };
}
