{ config, pkgs, ... }:
let
  inherit (config.boot.initrd.systemd) package;
  id128 = "${package}/bin/systemd-id128";
  keyctl = "${pkgs.keyutils}/bin/keyctl";
  openssl = "${pkgs.openssl}/bin/openssl";

  # The kernel also accepts firmware and built-in keys. Require the exact
  # certificate and hash authenticated by the UKI before activation.
  verify = pkgs.writeShellScript "verify-usr" ''
    set -euo pipefail
    if ! ${package}/bin/systemd-analyze --quiet condition \
      ConditionSecurity=uefi-secureboot ConditionSecurity=measured-os; then
      echo "This image requires Secure Boot and a measured boot with TPM 2.0." > /dev/console
      exit 1
    fi
    # PID 1 can fall back to a random ID. That would leave /var
    # undiscoverable on the next boot.
    if ! read -r uuid < /sys/class/dmi/id/product_uuid ||
       [[ $(${id128} show -P "$uuid") != "$1" ]]; then
      echo "This image requires a stable firmware UUID." > /dev/console
      exit 1
    fi
    trap 'echo "Image verification failed. Check the certificate and boot media." > /dev/console' ERR
    [[ $(< /sys/module/dm_verity/parameters/require_signatures) == Y ]]
    # Check the firmware keyring accepts the policy before installation or provisioning.
    [[ $(< /sys/kernel/security/ipe/enforce) == 1 ]]
    ${pkgs.coreutils}/bin/cat /ipe.p7b > /sys/kernel/security/ipe/new_policy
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
  security.lsm = [ "ipe" ];
  boot.kernelParams = [
    "systemd.machine_id=firmware"
    "module.sig_enforce=1"
    "lockdown=integrity"
    "sysctl.kernel.kexec_load_disabled=1"
    "root=tmpfs"
    "mount.usr=dissect"
    "mount.usrflags=ro,nodev,nosuid"
    # An attached installer can have the same hash-derived partition UUIDs.
    # Bind both devices to the disk selected by dissection.
    "rd.systemd.verity_usr_data=/dev/disk/by-designator/usr-verity-data"
    "rd.systemd.verity_usr_hash=/dev/disk/by-designator/usr-verity"
    # systemd 262 retries without a signature if signed activation fails.
    "dm_verity.require_signatures=1"
    "dm_verity.keyring_unsealed=1"
    "rd.systemd.verity_usr_options=root-hash-signature=auto,tpm2-measure-nvpcr=yes"
  ];
  boot.initrd.kernelModules = [ "dm_verity" ];
  boot.initrd.systemd = {
    additionalUpstreamUnits = [
      "initrd-usr-fs.target"
      "veritysetup-pre.target"
      "veritysetup.target"
    ];
    storePaths = [
      "${package}/lib/systemd/systemd-veritysetup"
      "${package}/lib/systemd/system-generators/systemd-veritysetup-generator"
      id128
      keyctl
      verify
      openssl
      "${pkgs.coreutils}/bin/base64"
      "${pkgs.coreutils}/bin/cat"
      "${pkgs.util-linux}/bin/blkid"
    ];
    services."systemd-veritysetup@usr" = {
      overrideStrategy = "asDropin";
      after = [ "systemd-modules-load.service" ];
      unitConfig.FailureAction = "poweroff-force";
      serviceConfig.ExecStartPre = "${verify} %m";
      # Mapping can succeed even if the filesystem header is unreadable.
      serviceConfig.ExecStartPost = "${pkgs.util-linux}/bin/blkid --probe --match-types erofs /dev/mapper/usr";
    };
  };
}
