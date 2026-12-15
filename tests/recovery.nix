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
  # Let the ESP arrive first. A late LUKS link must never trigger provisioning.
  boot.initrd.services.udev.rules = ''
    ACTION=="add", ENV{ID_FS_TYPE}=="crypto_LUKS", PROGRAM="${pkgs.coreutils}/bin/sleep 3", ENV{TEST_DELAY}="yes"
  '';
  boot.initrd.systemd.storePaths = [
    "${pkgs.coreutils}/bin/sleep"
    enroll
  ];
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
      # Removing the signature leaves the UKI measurements unchanged.
      uki=/boot/EFI/Linux/zen_1.efi
      cp "$uki" /run/unsigned.efi
      sbattach --remove /run/unsigned.efi
      mount --bind /run/unsigned.efi "$uki"
      if ${config.system.build.imagePolicy}/bin/image-policy; then exit 1; fi
      umount "$uki"
      PASSWORD=$(cat /var/lib/test-recovery) /usr/bin/image-reseal
      rm /var/lib/test-recovery
      echo "PASS reseal"
    fi
  '';
}
