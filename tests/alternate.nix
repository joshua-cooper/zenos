# This guest alone accepts the disposable recovery drive. The final
# boot must unlock with the new TPM binding and no recovery drive.
{ lib, pkgs, ... }:
{
  boot.initrd.systemd.services."systemd-cryptsetup@var".preStart = ''
    if [[ -b /dev/vdb ]]; then
      mkdir -p /etc/cryptsetup-keys.d
      ${pkgs.coreutils}/bin/head -c 64 /dev/vdb > /etc/cryptsetup-keys.d/var.key
    fi
  '';
  systemd.services.image-probe.script = lib.mkForce ''
    set -eu
    test -e /home/image-probe
    cmp /etc/machine-id /var/lib/image-probe
    if test -b /dev/vdb; then
      PASSWORD=$(head -c 64 /dev/vdb) /usr/bin/image-reseal
      echo 'PASS new signer'
    else
      test ! -e /var/lib/image-pending/4
      echo 'PASS new TPM enrollment'
    fi
    systemctl --no-block poweroff
  '';
}
