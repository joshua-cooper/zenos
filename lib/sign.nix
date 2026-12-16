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
    layout = layout.usb;
    tools = "${pkgs.systemdUkify}/lib/systemd";
  };
  text = builtins.readFile ./write-image.sh + builtins.readFile ./sign.sh;
}
