{
  config,
  lib,
  pkgs,
  ...
}:
let
  # Replace only the interactive prompt. Keep the real first-boot conditions
  # and ordering, and generate the throwaway passphrase inside the guest.
  enroll = pkgs.writeShellScript "enroll-test-password" ''
    set -eu
    secret=$(${pkgs.openssl}/bin/openssl rand -hex 32)
    NEWPASSWORD=$secret ${config.boot.initrd.systemd.package}/bin/systemd-cryptenroll \
      --unlock-tpm2-device=auto --password /dev/disk/by-designator/var-luks
    echo "$secret" > /sysroot/var/lib/test-recovery
  '';
in
{
  boot.initrd.systemd.storePaths = [ enroll ];
  boot.initrd.luks.devices.var.crypttabExtraOpts = [ "headless" ];
  boot.initrd.systemd.services.systemd-cryptenroll-firstboot = {
    unitConfig.FailureAction = "poweroff-force";
    serviceConfig.UMask = "0077";
    serviceConfig.ExecStart = [
      ""
      enroll
    ];
  };
  systemd.services.image-probe.script = lib.mkBefore ''
    if test -e /var/lib/image-probe && test -s /var/lib/test-recovery; then
      PASSWORD=$(cat /var/lib/test-recovery) /usr/bin/image-reseal
      rm /var/lib/test-recovery
      echo "PASS reseal"
    fi
  '';
}
