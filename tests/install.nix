installer:
{ lib, pkgs, ... }:
{
  # Release two loses the chance to commit until its second good boot.
  systemd.services.systemd-bless-boot.serviceConfig.ExecStartPost =
    "${pkgs.coreutils}/bin/touch /run/defer-commit";
  systemd.services.image-commit.unitConfig.ConditionPathExists = [ "!/run/defer-commit" ];
  systemd.services.image-probe.script = lib.mkBefore ''
    if test -b /dev/vdc; then
      install_disk() {
        ${installer}/bin/install-image /run/image/verity.crt /run/release "$1"
      }
      mkdir -p /run/{release,old}
      mount -o ro /dev/vdb /run/release
      mount /dev/vdc /run/old
      if install_disk /dev/vdc <<< 'ERASE /dev/vdc'; then exit 1; fi
      umount /run/old
      if install_disk /dev/vdc <<< 'ERASE /dev/vdb'; then exit 1; fi
      install_disk /dev/vdc <<< 'ERASE /dev/vdc'
      echo 'PASS installer'
      systemctl --no-block poweroff
      exit
    fi
  '';
}
