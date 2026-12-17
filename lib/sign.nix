{
  pkgs,
  payload,
  release,
  layout,
}:
pkgs.writeShellApplication {
  name = "sign-release";
  runtimeInputs = with pkgs; [
    coreutils
    diffutils
    findutils
    cpio
    openssl
    systemdUkify
    sbsigntool
    cryptsetup
    dosfstools
    mtools
  ];
  runtimeEnv = {
    inherit payload release;
    enrollment = ./secure-boot.txt;
    generateKeys = pkgs.writeShellScript "generate-keys" (builtins.readFile ./keys.sh);
    layout = layout.usb;
    tools = "${pkgs.systemdUkify}/lib/systemd";
  };
  text = ''
    ${builtins.readFile ./write-image.sh}
    sign_update() {
      ${builtins.readFile ./sign.sh}
    }
    ${builtins.readFile ./sign-release.sh}
  '';
}
