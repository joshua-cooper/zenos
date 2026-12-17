{ config, pkgs, ... }:
{
  # Socket activation, with the stock PC/SC access policy and idle exit.
  services.pcscd.enable = true;
  boot.initrd.systemd.tmpfiles.settings.image."/run/image/db.crt".C.mode = "0444";
  environment.systemPackages = [
    (import ../lib/image-sign.nix {
      inherit pkgs;
      inherit (config.system.image) id version;
      systemd = config.systemd.package;
      module = "${pkgs.yubico-piv-tool}/lib/libykcs11.so";
    })
  ];
}
