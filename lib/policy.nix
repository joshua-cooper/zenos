{ tpmOptions }:
{ config, pkgs, ... }:
let
  inherit (config.systemd) package;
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
  policy = pkgs.writeShellScriptBin "image-policy" ''
    set -eu
    ${pkgs.diffutils}/bin/cmp /run/systemd/pcrlock.json /boot/loader/pcrlock.json
    ${makePolicy} /boot/loader/pcrlock.json ${current} "$@"
    ${pkgs.coreutils}/bin/sync -f /boot
    ${pkgs.coreutils}/bin/cp /boot/loader/pcrlock.json /run/systemd/pcrlock.json
  '';
  prepare = pkgs.writeShellScript "prepare-image-policy" ''
    set -euo pipefail
    esp=/run/image-esp
    ${package.util-linux}/bin/mount -t vfat -o nodev,noexec,nosuid,umask=0077 \
      /dev/disk/by-designator/esp "$esp"
    if ! test -s "$esp/loader/pcrlock.json"; then
      # Never regenerate a policy just because a running release lost access.
      if test -b /dev/disk/by-designator/root-luks; then exit 0; fi
      uki=$(${package}/bin/bootctl --esp-path="$esp" --print-stub-path)
      ${makePolicy} "$esp/loader/pcrlock.json" "$uki"
    fi
    ${pkgs.coreutils}/bin/cp "$esp/loader/pcrlock.json" /run/systemd/pcrlock.json
  '';
in
{
  boot.initrd.availableKernelModules = [
    "vfat"
    "nls_cp437"
    "nls_iso8859_1"
  ];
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
    ];
    services.image-policy = {
      description = "Prepare TPM release policy";
      unitConfig.DefaultDependencies = false;
      requires = [ "sysusr-usr.mount" ];
      after = [
        "sysusr-usr.mount"
        "systemd-pcrosseparator.service"
        "systemd-pcrphase-initrd.service"
        "systemd-tpm2-setup-early.service"
      ];
      requiredBy = [ "systemd-repart.service" ];
      before = [ "systemd-repart.service" ];
      serviceConfig = {
        Type = "oneshot";
        RuntimeDirectory = "image-esp";
        PrivateMounts = true;
        ExecStart = prepare;
      };
    };
  };
  # These measurements describe the running system. They happen too late
  # to be inputs to the policy which unlocks root.
  systemd.tpm2.pcrphases.enable = true;
  systemd.additionalUpstreamSystemUnits = [
    "systemd-pcrmachine.service"
    "systemd-pcrfs-root.service"
    "systemd-pcrproduct.service"
    "systemd-pcrphase-factory-reset.service"
  ];
  systemd.services = {
    systemd-pcrmachine.wantedBy = [ "sysinit.target" ];
    systemd-pcrproduct.wantedBy = [ "sysinit.target" ];
    systemd-pcrfs-root.wantedBy = [ "sysinit.target" ];
    systemd-pcrphase-factory-reset.wantedBy = [ "factory-reset.target" ];
  };
  system.build.imagePolicy = policy;
  environment.systemPackages = [
    (pkgs.writeShellApplication {
      name = "image-reseal";
      runtimeInputs = [
        package
        pkgs.coreutils
        pkgs.util-linux
      ];
      text = ''
        exec 9>/run/image/update.lock
        flock -n 9
        systemd-analyze condition ConditionSecurity=uefi-secureboot ConditionSecurity=measured-os
        test "$(bootctl --print-esp-path)" = /boot
        test -s ${current}

        # Stage a fresh NV policy. A replacement TPM cannot authorize
        # changes to the previous one. Retain all non-TPM recovery slots.
        dir=$(mktemp -d /boot/loader/reseal.XXXXXX)
        trap 'rm -rf "$dir"' EXIT
        ${makePolicy} "$dir/pcrlock.json" ${current}
        if ! systemd-cryptenroll ${tpmOptions} --tpm2-public-key=/run/image/pcr.pem \
          --tpm2-pcrlock="$dir/pcrlock.json" --wipe-slot=tpm2 /dev/disk/by-designator/root-luks; then
          ${pcrlock} --policy="$dir/pcrlock.json" remove-policy
          exit 1
        fi
        mv -T "$dir/pcrlock.json" /boot/loader/pcrlock.json
        sync -f /boot
        cp /boot/loader/pcrlock.json /run/systemd/pcrlock.json
      '';
    })
  ];
}
