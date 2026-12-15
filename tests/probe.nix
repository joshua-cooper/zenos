{ config, pkgs, ... }:
{
  systemd.services.systemd-factory-reset-reboot.serviceConfig.EnvironmentFile = "-/run/test-tpm";
  systemd.services.image-probe = {
    wantedBy = [ "multi-user.target" ];
    unitConfig.DefaultDependencies = false;
    after = [
      "multi-user.target"
      "systemd-bless-boot.service"
      "image-commit.service"
    ];
    path = with pkgs; [
      util-linux
      cryptsetup
      keyutils
      kmod
      diffutils
      jq
      sbsigntool
      gnugrep
      systemd
    ];
    serviceConfig = {
      Type = "oneshot";
      StandardOutput = "journal+console";
    };
    unitConfig.FailureAction = "poweroff-force";
    script = ''
      set -eux
      bootctl status --no-pager
      bootctl is-installed
      if systemctl is-failed systemd-bless-boot.service image-commit.service; then exit 1; fi
      if test -f /run/defer-commit; then
        test -d /var/lib/image-pending/2
      else
        test ! -d /var/lib/image-pending/${config.system.image.version}
      fi
      test -s /run/image/efi/systemd-bootx64.efi.signed
      sbverify --cert /run/image/db.crt /boot/EFI/BOOT/BOOTX64.EFI
      sbverify --cert /run/image/db.crt /boot/EFI/systemd/systemd-bootx64.efi
      systemd-analyze condition ConditionSecurity=uefi-secureboot
      systemd-analyze condition ConditionSecurity=measured-os
      for unit in systemd-pcrmachine systemd-pcrfs@var systemd-pcrproduct; do
        systemctl is-active "$unit"
      done
      systemd-analyze nvpcrs
      for index in hardware verity cryptsetup login; do
        test -s /run/systemd/nvpcr/"$index".auth
      done
      test -s /run/image/verity.crt
      test -s /run/image/pcr.pem
      test -s /boot/loader/pcrlock.json
      test -s /run/systemd/pcrlock.json
      cmp /var/lib/systemd/pcrlock.json /run/systemd/pcrlock.json
      cmp /boot/loader/pcrlock.json /run/systemd/pcrlock.json
      cryptsetup luksDump --dump-json-metadata /dev/disk/by-designator/var-luks |
        jq -e '.tokens[] | select(.type == "systemd-tpm2") |
          ."tpm2-pcrs" == [7,12,13] and ."tpm2-pcr-bank" == "sha256" and
          .tpm2_pubkey_pcrs == [11] and .tpm2_pubkey_ref == "initrd" and
          .tpm2_pcrlock and (."tpm2-blob" | length) == 2'
      grep -F "[integrity]" /sys/kernel/security/lockdown
      grep -Fx 1 /proc/sys/kernel/kexec_load_disabled
      grep -Fx Y /sys/module/module/parameters/sig_enforce
      test "$(cat /sys/kernel/security/ipe/enforce)" = 1
      test "$(cat /sys/kernel/security/ipe/policies/image/active)" = 1
      test ! -d /sys/module/dummy
      module=$(modinfo -n dummy)
      cp "$module" /run/
      if insmod "/run/$(basename "$module")"; then exit 1; fi
      modprobe dummy
      test -d /sys/module/dummy
      veritysetup status usr | grep -F 'verified (with signature)'
      grep -Fx Y /sys/module/dm_verity/parameters/require_signatures
      keyctl list %:.dm-verity | grep -F 'asymmetric:'
      probe=$(keyctl add user probe sealed @s)
      if keyctl link "$probe" %:.dm-verity; then exit 1; fi
      cryptsetup status var
      cryptsetup status swap
      test "$(blockdev --getsize64 /dev/disk/by-designator/swap-luks)" = $((2 * 1024**3))
      key=/var/lib/cryptsetup-keys.d/swap.key
      test "$(stat -c %a:%u:%s "$key")" = 600:0:64
      test ! -e /run/repart/swap.key
      cryptsetup open --test-passphrase --key-file "$key" /dev/disk/by-designator/swap-luks
      swapon --show
      findmnt -rn -M /usr -t erofs -O ro,nodev,nosuid
      findmnt -rn -M /nix -t erofs -O ro,nodev,nosuid
      test "$(findmnt -nr -o TARGET -T /nix/store)" = /nix
      test "$(readlink /bin)" = usr/bin
      test /etc/.pwd.lock -ef /var/lib/nixos/etc/.pwd.lock
      test "$(findmnt -nr -o TARGET -R /usr)" = /usr
      findmnt -rn -M /etc -t erofs -O ro,nodev,nosuid
      test /etc/os-release -ef /usr/lib/os-release
      test /etc/os-release -ef /usr/etc/os-release
      test -x /usr/bin/bash
      test ! -L /usr/bin/bash
      test ! -e /etc/systemd/system-environment-generators/env-generator
      test ! -e /etc/systemd/generator-environment.json
      systemd-run --quiet --wait --pipe /usr/bin/bash -ec 'sleep 0; command -v fsck.btrfs' |
        grep -Fx /usr/bin/fsck.btrfs
      test -x /usr/lib/systemd/systemd
      test ! -L /usr/lib/systemd/systemd
      test -L /etc/systemd/system/default.target
      test -s /usr/etc/os-release
      test ! -L /usr/etc/os-release
      test -x /run/current-system/sw/bin/sh
      test -x /sbin/modprobe
      test -d /run/booted-system/kernel-modules/lib/modules/$(uname -r)
      test ! -e /run/nixos-etc-metadata
      findmnt -rn -M / -t tmpfs -O nodev,nosuid,noexec
      findmnt -rn -M /var -S /dev/mapper/var -t btrfs -O nodev,nosuid
      test "$(lsblk -ndo PARTUUID /dev/disk/by-designator/var-luks)" = "$(systemd-id128 -u var-partition-uuid)"
      findmnt -rn -M /home -t btrfs -O nodev,nosuid,noexec
      findmnt -rn -M /boot -t vfat -O nodev,nosuid,noexec,nosymfollow
      test "$(wc -l < /proc/swaps)" -eq 2
      systemctl is-active systemd-sysusers.service
      for file in activate dry-activate prepare-root bin/switch-to-configuration sw/bin/nix; do
        test ! -e "/run/current-system/$file"
      done
      findmnt -rn -M /etc/machine-id
      test ! -s /usr/etc/machine-id
      test "$(cat /etc/machine-id)" = "$(tr -d '-' </sys/class/dmi/id/product_uuid | tr A-F a-f)"
      grep -Ex 'zen-[0-9a-f]{6}' /proc/sys/kernel/hostname
      if test -e /var/lib/image-probe; then stage=again; else stage=first; fi
      if test "$stage" = first; then
        test ! -e /home/image-probe
      else
        test -e /home/image-probe
        cmp /etc/machine-id /var/lib/image-probe
      fi
      cp /etc/machine-id /var/lib/image-probe
      touch /home/image-probe
      if test -b /dev/vdb; then
        mkdir -p /run/update
        mount -o ro /dev/vdb /run/update
        # No privileges or payload files are needed to inspect a release.
        mkdir /run/metadata
        install -m 0444 /run/update/SHA256SUMS* /run/metadata/
        setpriv --reuid=65534 --regid=65534 --clear-groups /usr/bin/image-update --check /run/metadata
        if test "${config.system.image.version}" = 3; then
          if /run/current-system/sw/bin/image-update /run/update; then exit 1; fi
          touch /run/test-reset
        else
          /run/current-system/sw/bin/image-update /run/update
        fi
        umount /run/update
      fi
      echo "PASS ${config.system.image.version} $stage"
      if test -e /run/test-reset; then
        # A failed TPM operation must not leave a destructive EFI request.
        echo SYSTEMD_TPM2_DEVICE=device:/dev/missing > /run/test-tpm
        systemctl start systemd-factory-reset-request.service
        if systemctl start systemd-factory-reset-reboot.service; then exit 1; fi
        ${config.systemd.package}/lib/systemd/systemd-factory-reset status
        cmp /var/lib/systemd/pcrlock.json /run/systemd/pcrlock.json
        cmp /boot/loader/pcrlock.json /run/systemd/pcrlock.json
        rm /run/test-tpm
        systemctl reset-failed systemd-factory-reset-reboot.service
        systemctl stop systemd-factory-reset-request.service
        systemctl start factory-reset.target
      else
        systemctl --no-block poweroff
      fi
    '';
  };
}
