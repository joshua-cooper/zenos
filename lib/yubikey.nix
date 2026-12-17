{ pkgs, sign }:
pkgs.writeShellApplication {
  name = "sign-yubikey";
  runtimeInputs = [
    pkgs.coreutils
    pkgs.openssl
    pkgs.yubikey-manager
    sign
  ];
  runtimeEnv = {
    providerOptions = "";
    providerModules = "${pkgs.pkcs11-provider}/lib/ossl-modules";
    PKCS11_PROVIDER_MODULE = "${pkgs.yubico-piv-tool}/lib/libykcs11.so";
  };
  text = ''
    ${builtins.readFile ./yubikey.sh}
    ${builtins.readFile ./pin.sh}
    sign-release --pkcs11 "$@"
  '';
}
