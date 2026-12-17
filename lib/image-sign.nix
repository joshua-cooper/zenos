{
  pkgs,
  systemd,
  id,
  version,
  module,
  trust ? "/run/image",
  providerOptions ? "",
}:
let
  python = pkgs.python3.withPackages (p: [ p.pefile ]);
  # With explicit --uname, --stub and --tools, ukify needs no binutils.
  ukify = pkgs.runCommand "ukify.py" { } ''
    cp ${systemd.src}/src/ukify/ukify.py "$out"
  '';
in
pkgs.writeShellApplication {
  name = "image-sign";
  inheritPath = false;
  runtimeInputs = with pkgs; [
    coreutils
    diffutils
    findutils
    cpio
    openssl
    systemd
    sbsigntool
    cryptsetup
    gnutls.bin
    gnused
  ];
  runtimeEnv = {
    inherit
      id
      version
      trust
      providerOptions
      ;
    tools = "${systemd}/lib/systemd";
    providerModules = "${pkgs.pkcs11-provider}/lib/ossl-modules";
    PKCS11_PROVIDER_MODULE = module;
    templates = import ./payload-definitions.nix {
      inherit pkgs;
      release = "@release@";
    };
    policy = ./ipe.in;
  };
  text = ''
    ukify() {
      ${python}/bin/python3 -I ${ukify} "$@"
    }
    token_pin() {
      ${builtins.readFile ./pin.sh}
    }
    sign_update() {
      ${builtins.readFile ./sign.sh}
    }
    ${builtins.readFile ./image-sign.sh}
  '';
}
