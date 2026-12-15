installer:
{ lib, pkgs, ... }:
{
  services.fwupd.enable = true;

  # Simulate damage after the firmware accepted the UKI, or a failed unit.
  systemd.services.test-boot-health = {
    wantedBy = [ "multi-user.target" ];
    serviceConfig.Type = "oneshot";
    script = ''
      if test -e /boot/loader/drop-signature; then
        ${pkgs.sbsigntool}/bin/sbattach --remove "$(${pkgs.systemd}/bin/bootctl --print-stub-path)"
      fi
      test ! -e /boot/loader/fail-health
    '';
  };
  systemd.services.systemd-boot-check-no-failures.unitConfig.FailureAction = "poweroff-force";

  # Release two loses the chance to commit until its second good boot.
  systemd.services.systemd-bless-boot.serviceConfig.ExecStartPost =
    "${pkgs.coreutils}/bin/touch /run/defer-commit";
  systemd.services.image-commit.unitConfig.ConditionPathExists = [ "!/run/defer-commit" ];
  systemd.services.image-probe.script = lib.mkBefore ''
    if test -b /dev/vdc; then
      sbverify --cert /run/image/db.crt /run/fwupd-efi/fwupdx64.efi.signed
      systemctl start fwupd.service
      install_disk() {
        ${installer}/bin/install-image /run/image/verity.crt /run/release "$@"
      }
      test "$(blockdev --getsize64 /dev/disk/by-designator/swap-luks)" = $((4 * 1024**3))
      mkdir -p /run/{release,old}
      mount -o ro /dev/vdb /run/release
      mount /dev/vdc /run/old
      if install_disk /dev/vdc <<< 'ERASE /dev/vdc'; then exit 1; fi
      umount /run/old
      if install_disk /dev/vdc <<< 'ERASE /dev/vdb'; then exit 1; fi
      if install_disk /dev/vdc 0 <<< 'ERASE /dev/vdc'; then exit 1; fi
      if install_disk /dev/vdc 10 <<< 'ERASE /dev/vdc'; then exit 1; fi
      install_disk /dev/vdc 2 <<< 'ERASE /dev/vdc'
      echo 'PASS installer'
      systemctl --no-block poweroff
      exit
    fi
  '';
}
