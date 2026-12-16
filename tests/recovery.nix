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
    if test -f /run/image/alternate/db.crt; then
      # Keep a recovery copy on a separate disposable virtual disk.
      test -b /dev/vdc
      head -c 64 /var/lib/test-recovery > /dev/vdc
      touch /home/image-probe
      cp /etc/machine-id /var/lib/image-probe
      mount -o ro /dev/vdb /run/update --mkdir
      if /usr/bin/image-update --check /run/update; then exit 1; fi
      /usr/bin/image-update --check --alternate /run/update
      /usr/bin/image-update --alternate /run/update < /var/lib/test-recovery
      echo "PASS switch signer"
      systemctl --no-block poweroff
      exit
    fi
    if test -e /var/lib/image-probe && test -s /var/lib/test-recovery; then
      # Removing the signature leaves the UKI measurements unchanged.
      uki=/boot/EFI/Linux/zen_1.efi
      cp "$uki" /run/unsigned.efi
      sbattach --remove /run/unsigned.efi
      mount --bind /run/unsigned.efi "$uki"
      if ${config.system.build.imagePolicy}/bin/image-policy; then exit 1; fi
      umount "$uki"

      # Lose the retirement copy after enrollment, then retry on the
      # same NV index. No update can commit while both policies exist.
      reseal() { PASSWORD=$(cat /var/lib/test-recovery) /usr/bin/image-reseal; }
      policy=/var/lib/systemd/pcrlock.json
      cp "$policy" /run/original.json
      ln -s /dev/full /run/image/retiring.json
      if reseal; then exit 1; fi
      rm /run/image/retiring.json
      cmp /run/original.json "$policy"
      if ${config.system.build.imagePolicy}/bin/image-policy; then exit 1; fi
      cp "$policy.next" /run/staged.json
      reseal
      cmp /run/staged.json "$policy"
      test ! -e "$policy.next"
      rm /var/lib/test-recovery
      echo "PASS reseal"
    fi
  '';
}
