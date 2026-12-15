{ config, pkgs, ... }:
let
  inherit (config.boot.initrd.systemd) package;
  keyctl = "${pkgs.keyutils}/bin/keyctl";
  openssl = "${pkgs.openssl}/bin/openssl";

  # The kernel also accepts firmware and built-in keys. Require the exact
  # certificate and hash authenticated by the UKI before activation.
  verify = pkgs.writeShellScript "verify-usr" ''
    set -euo pipefail
    [[ $(< /sys/module/dm_verity/parameters/require_signatures) == Y ]]
    cert=/etc/verity.d/release.crt
    ${openssl} x509 -in "$cert" -outform DER | ${keyctl} padd asymmetric "" %:.dm-verity
    ${keyctl} restrict_keyring %:.dm-verity
    ${package}/bin/udevadm info --query=property --value \
      --property=ID_DISSECT_PART_ROOTHASH_SIG /dev/disk/by-designator/usr-verity-data |
      ${pkgs.coreutils}/bin/base64 --decode |
      ${openssl} cms -verify -binary -inform DER -nointern -noverify -certfile "$cert" \
        -content /etc/verity.d/usrhash -out /dev/null
  '';
in
{
  boot.kernelParams = [
    # systemd 262 retries without a signature if signed activation fails.
    "dm_verity.require_signatures=1"
    "dm_verity.keyring_unsealed=1"
    "rd.systemd.verity_usr_options=root-hash-signature=auto,tpm2-measure-nvpcr=yes"
  ];
  boot.initrd.kernelModules = [ "dm_verity" ];
  boot.initrd.systemd = {
    storePaths = [
      keyctl
      verify
      openssl
      "${pkgs.coreutils}/bin/base64"
    ];
    services."systemd-veritysetup@usr" = {
      overrideStrategy = "asDropin";
      after = [ "systemd-modules-load.service" ];
      unitConfig.AssertSecurity = [
        "uefi-secureboot"
        "measured-os"
      ];
      serviceConfig.ExecStartPre = verify;
    };
  };
}
