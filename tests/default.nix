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
  fourth = build "4" [ ./alternate.nix ];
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
      opensc
      gnugrep
      e2fsprogs
      second.assemble
    ];
    runtimeEnv = {
      tests = ./.;
      providerModules = "${pkgs.pkcs11-provider}/lib/ossl-modules";
      PKCS11_PROVIDER_MODULE = "${pkgs.softhsm}/lib/softhsm/libsofthsm2.so";
      generateKeys = ../lib/keys.sh;
      firmware = "${pkgs.OVMFFull.fd}/FV";
      assembleFirst = pkgs.lib.getExe first.assemble;
      signFirst = pkgs.lib.getExe first.sign;
      unsigned = second.payload.update;
      hostSign = pkgs.lib.getExe (
        import ../lib/image-sign.nix {
          inherit pkgs;
          systemd = pkgs.systemd;
          id = "zen";
          version = "1";
          trust = "running";
          module = "${pkgs.softhsm}/lib/softhsm/libsofthsm2.so";
          providerOptions = "pkcs11-module-quirks = no-deinit";
        }
      );
      signSecond = pkgs.lib.getExe second.sign;
      signThird = pkgs.lib.getExe third.sign;
      signFourth = pkgs.lib.getExe fourth.sign;
    };
    text = builtins.readFile ./smoke.sh;
  };
}
