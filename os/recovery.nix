{ config, pkgs, ... }:
let
  inherit (config.boot.initrd.systemd) package;
  cryptsetup = "${pkgs.cryptsetup}/bin/cryptsetup";
  jq = "${pkgs.jq}/bin/jq";
  # The first-boot wizard treats an empty answer as success. Confirm
  # TPM-only access while it is still possible to enroll a recovery key.
  confirm = pkgs.writeShellScript "confirm-disk-recovery" ''
    set -euo pipefail
    while true; do
      count=$(${cryptsetup} luksDump --dump-json-metadata /dev/disk/by-designator/var-luks |
        ${jq} -e '(.keyslots | keys) - [.tokens[] | select(.type == "systemd-tpm2") | .keyslots[]] | length')
      if (( count > 0 )); then exit 0; fi
      echo "This disk has no recovery method. A firmware or TPM change could lock you out."
      read -r -p 'Press Enter to retry enrollment or type TPM ONLY to continue: ' answer
      if [[ $answer == "TPM ONLY" ]]; then exit 0; fi
      ${package}/bin/systemd-cryptenroll --firstboot --unlock-headless --mute-console=yes || true
    done
  '';
in
{
  boot.initrd.systemd.storePaths = [
    confirm
    cryptsetup
    jq
  ];
  boot.initrd.systemd.services.systemd-cryptenroll-firstboot = {
    # Append a second command to the upstream oneshot, using the same console.
    serviceConfig.ExecStart = confirm;
    unitConfig.FailureAction = "poweroff-force";
  };
}
