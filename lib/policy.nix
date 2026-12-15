{ tpmOptions }:
{ config, pkgs, ... }:
let
  inherit (config.systemd) package;
  current = "/boot/EFI/Linux/${config.system.image.id}_${config.system.image.version}.efi";
  pcrlock = "${package}/lib/systemd/systemd-pcrlock";
  makePolicy = config.system.build.imagePcrlock;
  saved = "/var/lib/systemd/pcrlock.json";
  reset = "${package}/lib/systemd/systemd-factory-reset";
  # UKI measurements do not cover the Authenticode signature. Check the
  # counted filename before blessing and the stable name after the rename.
  verifyEFI = pkgs.writeShellScript "verify-installed-efi" ''
    set -eu
    uki=''${1:-$(${package}/bin/bootctl --print-stub-path)}
    for file in "$uki" /boot/EFI/systemd/systemd-bootx64.efi /boot/EFI/BOOT/BOOTX64.EFI; do
      if ! ${pkgs.sbsigntool}/bin/sbverify --cert /run/image/db.crt "$file"; then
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
      ${pkgs.coreutils}/bin/cp "$1" /run/image/retiring.json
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
  publishSaved = ''
    ${publish} /boot ${saved}
    ${pkgs.coreutils}/bin/cp ${saved} /run/systemd/pcrlock.json
  '';
  policy = pkgs.writeShellScriptBin "image-policy" ''
    set -eu
    ${pkgs.diffutils}/bin/cmp ${saved} /run/systemd/pcrlock.json
    ${pkgs.diffutils}/bin/cmp ${saved} /boot/loader/pcrlock.json
    ${verifyEFI} ${current}
    ${makePolicy} /boot ${saved} ${current} "$@"
    ${publishSaved}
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
        ${pkgs.diffutils}/bin/cmp ${saved} /run/systemd/pcrlock.json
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

        # Stage a fresh NV policy. A replacement TPM cannot authorize
        # changes to the previous one. Retain all non-TPM recovery slots.
        dir=$(mktemp -d /var/lib/systemd/reseal.XXXXXX)
        trap 'rm -rf "$dir"' EXIT
        export SYSTEMD_XBOOTLDR_PATH="$dir"
        cp ${saved} "$dir/old.json"
        ${makePolicy} /boot "$dir/pcrlock.json" ${current}
        if ! systemd-cryptenroll ${tpmOptions} --tpm2-public-key=/run/image/pcr.pem \
          --tpm2-pcrlock="$dir/pcrlock.json" --wipe-slot=tpm2 /dev/disk/by-designator/var-luks; then
          ${retire} "$dir/pcrlock.json"
          exit 1
        fi
        mv -T "$dir/pcrlock.json" ${saved}
        sync -f /var
        ${publishSaved}
        # Old LUKS headers still reference the old NV index. Retire it
        # only when the storage root key identifies the same TPM.
        if jq -se '.[0].srkHandle == .[1].srkHandle and .[0].nvIndex != .[1].nvIndex' \
          "$dir/old.json" ${saved} >/dev/null; then
          ${retire} "$dir/old.json"
        fi
      '';
    })
  ];
}
