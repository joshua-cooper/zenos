{ config, pkgs, ... }:
let
  inherit (config.systemd) package;
  pcrlock = "${package}/lib/systemd/systemd-pcrlock";
  makePolicy = pkgs.writeShellScript "make-image-policy" ''
    set -euo pipefail
    esp=$1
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
      --policy="$esp/loader/pcrlock.json" make-policy
  '';
  policy = pkgs.writeShellScriptBin "image-policy" ''
    set -eu
    ${makePolicy} /boot /boot/EFI/Linux/${config.system.image.id}_${config.system.image.version}.efi "$@"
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
      ${makePolicy} "$esp" "$uki"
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
  environment.systemPackages = [ policy ];
  systemd.services.systemd-bless-boot.serviceConfig.ExecStartPost = "${policy}/bin/image-policy";
}
