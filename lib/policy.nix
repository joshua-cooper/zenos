{ tpmOptions }:
{ config, pkgs, ... }:
let
  inherit (config.systemd) package;
  udevadm = "${config.boot.initrd.systemd.package}/bin/udevadm";
  current = "/boot/EFI/Linux/${config.system.image.id}_${config.system.image.version}.efi";
  pcrlock = "${package}/lib/systemd/systemd-pcrlock";
  makePolicy = pkgs.writeShellScript "make-image-policy" ''
    set -euo pipefail
    target=$1
    shift
    dir=$(${pkgs.coreutils}/bin/mktemp -d /run/measure.XXXXXX)
    trap '${pkgs.coreutils}/bin/rm -rf "$dir"' EXIT
    ${pcrlock} --pcrlock="$dir/240-policy.pcrlock" lock-secureboot-policy
    ${pcrlock} --pcrlock="$dir/620-authority.pcrlock" lock-secureboot-authority
    i=0
    for uki in "$@"; do
      ${pcrlock} --pcrlock="$dir/650-uki.pcrlock.d/$i.pcrlock" lock-uki "$uki"
      ((++i))
    done

    # A changing .cred on the ESP would also change PCR 12. Keep only
    # the public NV policy there, outside the stub's credentials path.
    SYSTEMD_XBOOTLDR_PATH="$dir" ${pcrlock} --strict=yes --pcr=7 --pcr=11 --pcr=12 --pcr=13 \
      --components=${package}/lib/pcrlock.d --components="$dir" \
      --policy="$target" make-policy
  '';
  saved = "/var/lib/systemd/pcrlock.json";
  reset = "${package}/lib/systemd/systemd-factory-reset";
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
  # /var holds the original policy. Publish a copy for use before unlock.
  publish = pkgs.writeShellScript "publish-image-policy" ''
    set -eu
    ${pkgs.coreutils}/bin/cp ${saved} /boot/loader/pcrlock.new
    ${pkgs.coreutils}/bin/mv -T /boot/loader/pcrlock.new /boot/loader/pcrlock.json
    ${pkgs.coreutils}/bin/sync -f /boot
    ${pkgs.coreutils}/bin/cp ${saved} /run/systemd/pcrlock.json
  '';
  policy = pkgs.writeShellScriptBin "image-policy" ''
    set -eu
    ${pkgs.diffutils}/bin/cmp ${saved} /run/systemd/pcrlock.json
    ${pkgs.diffutils}/bin/cmp ${saved} /boot/loader/pcrlock.json
    ${makePolicy} ${saved} ${current} "$@"
    exec ${publish}
  '';
  prepare = pkgs.writeShellScript "prepare-image-policy" ''
    set -euo pipefail
    # The ESP may appear before the LUKS links. Wait just for the
    # partitions on its disk before deciding this is a fresh install.
    esp=$(${udevadm} info --query=path /dev/disk/by-designator/esp)
    partitions=(/sys"''${esp%/*}"/*/partition)
    ${udevadm} wait --timeout=60 "''${partitions[@]%/partition}"

    if test -b /dev/disk/by-designator/var-luks; then
      # A missing policy on a provisioned machine requires recovery.
      if test -s /efi/loader/pcrlock.json; then
        ${pkgs.coreutils}/bin/cp /efi/loader/pcrlock.json /run/systemd/pcrlock.json
      fi
    elif test -b /dev/disk/by-designator/swap-luks; then
      echo "Missing /var for this machine. After a board change, use REBIND on the installer." >&2
      exit 1
    else
      # Generate our own NV index, even when the ESP already contains a policy.
      uki=$(${package}/bin/bootctl --esp-path=/efi --print-stub-path)
      ${makePolicy} /run/systemd/pcrlock.json "$uki"
      ${pkgs.coreutils}/bin/cp /run/systemd/pcrlock.json /efi/loader/pcrlock.json
      ${pkgs.coreutils}/bin/sync -f /efi
    fi
  '';
in
{
  boot.initrd.systemd = {
    tpm2 = {
      enable = true;
      pcrphases.enable = true;
      pcrosseparator.enable = true;
    };
    contents."/usr/lib/nvpcr".source = "${config.boot.initrd.systemd.package}/lib/nvpcr";
    additionalUpstreamUnits = [ "systemd-pcrnvdone.service" ];
    services.systemd-pcrnvdone.wantedBy = [ "sysinit.target" ];
    storePaths = [
      prepare
      makePolicy
      "${package}/bin/bootctl"
      pcrlock
      "${package}/lib/pcrlock.d"
      "${pkgs.coreutils}/bin/cp"
      "${pkgs.coreutils}/bin/mktemp"
      "${pkgs.coreutils}/bin/rm"
      "${pkgs.coreutils}/bin/sync"
    ];
    services.image-policy = {
      description = "Prepare TPM release policy";
      unitConfig.DefaultDependencies = false;
      requires = [ "efi.mount" ];
      after = [
        "efi.mount"
        "systemd-pcrosseparator.service"
        "systemd-pcrphase-initrd.service"
        "systemd-tpm2-setup-early.service"
      ];
      requiredBy = [ "systemd-repart.service" ];
      before = [ "systemd-repart.service" ];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = prepare;
      };
    };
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
        test -s ${current}

        # Stage a fresh NV policy. A replacement TPM cannot authorize
        # changes to the previous one. Retain all non-TPM recovery slots.
        dir=$(mktemp -d /var/lib/systemd/reseal.XXXXXX)
        trap 'rm -rf "$dir"' EXIT
        export SYSTEMD_XBOOTLDR_PATH="$dir"
        cp ${saved} "$dir/old.json"
        ${makePolicy} "$dir/pcrlock.json" ${current}
        if ! systemd-cryptenroll ${tpmOptions} --tpm2-public-key=/run/image/pcr.pem \
          --tpm2-pcrlock="$dir/pcrlock.json" --wipe-slot=tpm2 /dev/disk/by-designator/var-luks; then
          ${retire} "$dir/pcrlock.json"
          exit 1
        fi
        mv -T "$dir/pcrlock.json" ${saved}
        sync -f /var
        ${publish}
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
