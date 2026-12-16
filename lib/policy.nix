{ tpmOptions }:
{ config, pkgs, ... }:
let
  inherit (config.systemd) package;
  current = "/boot/EFI/Linux/${config.system.image.id}_${config.system.image.version}.efi";
  pcrlock = "${package}/lib/systemd/systemd-pcrlock";
  makePolicy = config.system.build.imagePcrlock;
  saved = "/var/lib/systemd/pcrlock.json";
  pending = "${saved}.next";
  reset = "${package}/lib/systemd/systemd-factory-reset";
  # UKI measurements do not cover the Authenticode signature. Check the
  # counted filename before blessing and the stable name after the rename.
  verifyEFI = pkgs.writeShellScript "verify-installed-efi" ''
    set -eu
    uki=''${1:-$(${package}/bin/bootctl --print-stub-path)}
    for file in "$uki" /boot/EFI/systemd/systemd-bootx64.efi /boot/EFI/BOOT/BOOTX64.EFI; do
      if ! ${pkgs.sbsigntool}/bin/sbverify --cert /run/image/db.crt "$file"; then
        # A key change boots through the previous systemd-boot. The UKI
        # itself must always match the current signing identity.
        if [[ $file != "$uki" && -f /run/image/alternate/db.crt ]] &&
           ${pkgs.sbsigntool}/bin/sbverify --cert /run/image/alternate/db.crt "$file"; then
          continue
        fi
        echo "Cannot verify installed EFI file $file" >&2
        exit 1
      fi
    done
  '';
  # remove-policy unlinks its input even when the TPM times out. All
  # callers hold the update lock. Keep the original intact for retries.
  retire = pkgs.writeShellScript "retire-image-policy" ''
    set -eu
    export SYSTEMD_XBOOTLDR_PATH=/run/image
    for delay in 0 1 2; do
      ${pkgs.coreutils}/bin/sleep "$delay"
      ${pkgs.coreutils}/bin/cp -T "$1" /run/image/retiring.json
      if ${pcrlock} --policy=/run/image/retiring.json remove-policy; then exit 0; fi
    done
    exit 1
  '';
  publish = pkgs.writeShellScript "publish-image-policy" ''
    set -eu
    ${pkgs.coreutils}/bin/cp -T "$2" "$1/loader/pcrlock.new"
    ${pkgs.coreutils}/bin/mv -T "$1/loader/pcrlock.new" "$1/loader/pcrlock.json"
    ${pkgs.coreutils}/bin/sync -f "$1"
  '';
  # /var holds the original policy. Publish a copy for use before unlock.
  publishPolicy = file: ''
    ${publish} /boot ${file}
    ${pkgs.coreutils}/bin/cp ${file} /run/systemd/pcrlock.json
  '';
  checkPolicy = ''
    if test -e ${pending}; then
      echo "Finish image-reseal before updating or resetting." >&2
      exit 1
    fi
    ${pkgs.diffutils}/bin/cmp ${saved} /run/systemd/pcrlock.json
  '';
  policy = pkgs.writeShellScriptBin "image-policy" ''
    set -eu
    ${checkPolicy}
    ${pkgs.diffutils}/bin/cmp ${saved} /boot/loader/pcrlock.json
    ${verifyEFI} ${current}
    ${makePolicy} /boot ${saved} ${current} "$@"
    ${publishPolicy saved}
  '';
in
{
  imports = [ ./pcrlock.nix ];
  system.build.imagePublishPolicy = publish;
  system.build.imageVerifyEFI = verifyEFI;
  boot.initrd.systemd = {
    contents."/usr/lib/nvpcr".source = "${config.boot.initrd.systemd.package}/lib/nvpcr";
    additionalUpstreamUnits = [ "systemd-pcrnvdone.service" ];
    services.systemd-pcrnvdone.wantedBy = [ "sysinit.target" ];
  };
  # These measurements describe the running system. They happen too late
  # to be inputs to the policy which unlocks /var.
  systemd.tpm2.pcrphases.enable = true;
  systemd.additionalUpstreamSystemUnits = [
    "systemd-pcrmachine.service"
    "systemd-pcrfs@.service"
    "systemd-pcrproduct.service"
    "systemd-pcrphase-factory-reset.service"
  ];
  systemd.services = {
    systemd-pcrmachine.wantedBy = [ "sysinit.target" ];
    systemd-pcrproduct.wantedBy = [ "sysinit.target" ];
    systemd-pcrphase-factory-reset.wantedBy = [ "factory-reset.target" ];
    # Retire just our NV index at the point of reboot. A queued request
    # can still be cancelled. Other software may have keys on this TPM.
    systemd-tpm2-clear.enable = false;
    systemd-factory-reset-reboot = {
      unitConfig.Requisite = "systemd-factory-reset-request.service";
      serviceConfig.Type = "oneshot";
      script = ''
        exec 9>/run/image/update.lock
        ${pkgs.util-linux}/bin/flock -w 60 9
        status=0
        ${reset} status || status=$?
        test "$status" = 11 # Reset is pending for the next boot.
        ${checkPolicy}
        exec ${retire} ${saved}
      '';
      postStop = ''
        if [[ $SERVICE_RESULT != success ]]; then
          exec ${reset} cancel
        fi
      '';
    };
  };
  system.build.imagePolicy = policy;
  environment.systemPackages = [
    (pkgs.writeShellApplication {
      name = "image-reseal";
      runtimeInputs = [
        package
        pkgs.coreutils
        pkgs.util-linux
        pkgs.jq
      ];
      text = ''
        exec 9>/run/image/update.lock
        flock -n 9
        systemd-analyze condition ConditionSecurity=uefi-secureboot ConditionSecurity=measured-os
        test "$(bootctl --print-esp-path)" = /boot
        ${verifyEFI} ${current}

        # Keep both policies until retirement succeeds. On retry, pcrlock
        # reuses the staged index and cryptenroll recognizes its key slot.
        if test -e ${pending}; then echo "Resuming interrupted TPM enrollment."; fi
        old=$(jq -er .nvIndex ${saved})
        ${makePolicy} /boot ${pending} ${current}
        sync -f /var
        new=$(jq -er .nvIndex ${pending})
        sameTPM=$(jq -s '.[0].srkHandle == .[1].srkHandle' ${saved} ${pending})
        systemd-cryptenroll ${tpmOptions} --tpm2-public-key=/run/image/pcr.pem \
          --tpm2-pcrlock=${pending} --wipe-slot=tpm2 /dev/disk/by-designator/var-luks
        ${publishPolicy pending}

        # Old LUKS headers still reference the previous index. A power
        # cut can land between its removal and the final rename below.
        if [[ $sameTPM == true && $old != "$new" ]] && ! ${retire} ${saved}; then
          ${pkgs.tpm2-tools}/bin/tpm2_getcap -T device:/dev/tpmrm0 handles-nv-index |
            ${pkgs.gawk}/bin/awk -v old="$old" -v new="$new" '
              !/^- 0x[[:xdigit:]]+$/ { invalid = 1 }
              { present[strtonum($2)] = 1 }
              END { exit invalid || old in present || !(new in present) }
            '
        fi
        mv -T ${pending} ${saved}
        sync -f /var
        echo "TPM enrollment complete. Verify automatic unlock on a cold boot."
      '';
    })
  ];
}
