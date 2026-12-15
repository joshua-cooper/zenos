{ config, pkgs, ... }:
{
  systemd.services.image-probe = {
    wantedBy = [ "multi-user.target" ];
    after = [
      "local-fs.target"
      "swap.target"
    ];
    path = with pkgs; [
      util-linux
      cryptsetup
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
      systemd-analyze condition ConditionSecurity=uefi-secureboot
      systemd-analyze condition ConditionSecurity=measured-os
      grep -F "[integrity]" /sys/kernel/security/lockdown
      grep -Fx Y /sys/module/module/parameters/sig_enforce
      veritysetup status usr
      cryptsetup status root
      cryptsetup status swap
      swapon --show
      findmnt -rn -M /usr -t erofs -O ro
      findmnt -rn -M /nix -t erofs -O ro
      findmnt -rn -M /home -t btrfs
      test "$(wc -l < /proc/swaps)" -eq 2
      test ! -e /run/current-system/sw/bin/nix
      if test -e /var/lib/image-probe; then stage=again; else stage=first; fi
      if test "$stage" = first; then
        test ! -e /home/image-probe
      else
        test -e /home/image-probe
      fi
      touch /var/lib/image-probe /home/image-probe
      if test -b /dev/vdb; then
        mkdir -p /run/update
        mount -o ro /dev/vdb /run/update
        ${config.systemd.package}/lib/systemd/systemd-sysupdate --transfer-source=/run/update list
        ${config.systemd.package}/lib/systemd/systemd-sysupdate --transfer-source=/run/update update
        umount /run/update
      fi
      if test "${config.system.image.version}" = 2 && test "$stage" = again; then
        systemctl start systemd-factory-reset-request.service
      fi
      echo "PASS ${config.system.image.version} $stage"
      systemctl --no-block poweroff
    '';
  };
}
