{ config, pkgs, ... }:
let
  inherit (config.systemd) package;
  pcrlock = "${package}/lib/systemd/systemd-pcrlock";
  policy = pkgs.writeShellScript "image-pcrlock" ''
    set -euo pipefail
    if [[ ! -e /sys/class/tpm/tpm0/pcr-sha256/11 ]]; then
      echo "A TPM with an active SHA-256 bank is required." >&2
      exit 1
    fi

    dir=$(${pkgs.coreutils}/bin/mktemp -d /run/measure.XXXXXX)
    trap '${pkgs.coreutils}/bin/rm -rf "$dir"' EXIT
    ${pcrlock} --pcrlock="$dir/240-policy.pcrlock" lock-secureboot-policy
    ${pcrlock} --pcrlock="$dir/620-authority.pcrlock" lock-secureboot-authority
    if [[ $1 == --check ]]; then
      # Check the installer measurements without allocating an NV index.
      action=(predict)
    else
      action=(--policy="$1" make-policy)
    fi
    shift
    i=0
    for uki in "$@"; do
      ${pcrlock} --pcrlock="$dir/650-uki.pcrlock.d/$i.pcrlock" lock-uki "$uki"
      ((++i))
    done

    # A changing .cred on the ESP would also change PCR 12. Keep only
    # the public NV policy there, outside the stub's credentials path.
    SYSTEMD_XBOOTLDR_PATH="$dir" ${pcrlock} --strict=yes --pcr=7 --pcr=11 --pcr=12 --pcr=13 \
      --components=${package}/lib/pcrlock.d --components="$dir" "''${action[@]}"
  '';
in
{
  system.build.imagePcrlock = policy;
  boot.initrd.systemd = {
    tpm2 = {
      enable = true;
      pcrphases.enable = true;
      pcrosseparator.enable = true;
    };
    storePaths = [
      policy
      pcrlock
      "${package}/lib/pcrlock.d"
      "${pkgs.coreutils}/bin/mktemp"
      "${pkgs.coreutils}/bin/rm"
    ];
  };
}
