{ config, pkgs, ... }:
let
  inherit (config.boot.initrd.systemd) package;

  # systemd 262 can retry activation without a kernel-trusted signature.
  # Check the discovered signature against the exact certificate and hash
  # authenticated by the UKI. Never trust a certificate from the CMS itself.
  verify = pkgs.writeShellScript "verify-usr" ''
    set -euo pipefail
    ${package}/bin/udevadm info --query=property --value \
      --property=ID_DISSECT_PART_ROOTHASH_SIG /dev/disk/by-designator/usr-verity-data |
      ${pkgs.coreutils}/bin/base64 --decode |
      ${pkgs.openssl}/bin/openssl cms -verify -binary -inform DER \
        -nointern -noverify -certfile /etc/verity.d/release.crt \
        -content /etc/verity.d/usrhash -out /dev/null
  '';
in
{
  boot.initrd.systemd = {
    storePaths = [
      verify
      "${pkgs.openssl}/bin/openssl"
      "${pkgs.coreutils}/bin/base64"
    ];
    services."systemd-veritysetup@usr" = {
      overrideStrategy = "asDropin";
      unitConfig.AssertSecurity = [
        "uefi-secureboot"
        "measured-os"
      ];
      serviceConfig.ExecStartPre = verify;
    };
  };
}
