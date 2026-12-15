{ config, pkgs, ... }:
let
  probe = pkgs.writeShellScript "probe-container" ''
    set -eu
    systemd-run --quiet --wait --pipe /usr/bin/bash -ec 'sleep 0'
    findmnt -rn -M / -t tmpfs
    findmnt -rn -M /usr -t erofs -O ro
    test -s /etc/ssl/certs/ca-certificates.crt
    test -x /run/current-system/sw/bin/bash
    test -s /etc/nsswitch.conf
    if ${pkgs.pamtester}/bin/pamtester login tester authenticate <<< wrong; then exit 1; fi
    ${pkgs.pamtester}/bin/pamtester login tester authenticate acct_mgmt open_session \
      < "$CREDENTIALS_DIRECTORY/pam.test"
    uid=$(id -u tester)
    systemctl is-active "user@$uid.service"
    XDG_RUNTIME_DIR="/run/user/$uid" setpriv --reuid=tester --regid=tester --init-groups \
      systemd-run --user --quiet --wait --pipe /usr/bin/bash -ec 'sleep 0'
    setpriv --reuid=tester --regid=tester --init-groups loginctl --no-pager
    echo "PASS container"
  '';
  unit = pkgs.writeText "probe.service" ''
    [Unit]
    After=multi-user.target systemd-logind.service
    SuccessAction=exit
    FailureAction=exit-force
    FailureActionExitStatus=1
    [Service]
    Type=oneshot
    ImportCredential=pam.test
    ExecStart=${probe}
    StandardOutput=journal+console
  '';
in
{
  imports = [ ../os/containers.nix ];
  services.homed.enable = true;
  services.homed.promptOnFirstBoot = false;
  systemd.services.image-probe.preStart = ''
    if ! test -e /var/lib/image-probe; then
      test ! -e /home/tester.home
      exit
    fi
    umask 077
    ${pkgs.openssl}/bin/openssl rand -hex 24 > /run/pam.test
    NEWPASSWORD=$(cat /run/pam.test) homectl create tester -P --no-ask-password \
      --storage=luks --disk-size=1G --fs-type=btrfs --shell=/run/current-system/sw/bin/bash
    PASSWORD=$(cat /run/pam.test) homectl activate tester --no-ask-password
    findmnt -rn -M /home/tester -t btrfs -O nodev,nosuid
    cp ${pkgs.coreutils}/bin/true /home/tester/true
    /home/tester/true
    # nsresourced can start successfully with its BPF interfaces disabled.
    systemd-run --wait --pipe -p PrivateUsers=managed /usr/bin/cat /proc/self/uid_map |
      grep -E '^ *0 +[1-9][0-9]* +65536$'
    ${config.systemd.package}/bin/systemd-nspawn -M volatile -D / --bind-user=tester \
      --register=no --console=read-only --load-credential=pam.test:/run/pam.test \
      --load-credential=systemd.extra-unit.probe.service:${unit} \
      -b systemd.wants=probe.service systemd.firstboot=no
  '';
}
