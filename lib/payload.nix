{
  pkgs,
  config,
  release,
  sizes,
  installer,
}:
let
  inherit (config.boot.uki.settings) UKI;
  usr = import ./usr.nix { inherit config pkgs; };
  cmdline =
    params:
    let
      prefix = "${params} rd.usrhash=";
    in
    # Linux x86 reserves 2048 bytes including the terminating NUL.
    assert pkgs.lib.assertMsg (
      builtins.stringLength prefix + 64 < 2048
    ) "The UKI command line would truncate the verity hash. Shorten boot.kernelParams.";
    pkgs.lib.escapeShellArg prefix;
  definitions = import ./payload-definitions.nix { inherit pkgs release; };
  # Store paths inside EROFS and the initrds are for the target, just
  # as in Nixpkgs' repart and initrd builders. Keep the two builds separate
  # so changing the initrd or command line does not repack /usr.
  component =
    name: nativeBuildInputs:
    pkgs.runCommand "${release}-${name}" {
      inherit nativeBuildInputs;
      __structuredAttrs = true;
      unsafeDiscardReferences.out = true;
    };
  partitions =
    component "partitions"
      (with pkgs; [
        systemd
        erofs-utils
        jq
      ])
      ''
        set -o pipefail
        mkdir -p "$out/repart.d"
        # SOURCE_DATE_EPOCH would override -T and preserve per-file timestamps.
        ${usr} |
          env -u SOURCE_DATE_EPOCH mkfs.erofs --tar=f --all-root -T 1 -U 00000000-0000-0000-0000-000000000000 \
            -zzstd,6 -C16384 -Eztailpacking --workers="$NIX_BUILD_CORES" usr.raw

        if (( $(stat -c %s usr.raw) > ${toString sizes.usr} * 1024**2 )); then
          echo "The compressed usr filesystem exceeds slotGiB" >&2
          exit 1
        fi
        # With no destination, --extract decodes every file in memory.
        fsck.erofs --extract usr.raw
        cp -L ${definitions}/*.conf "$out/repart.d/"
        systemd-repart --offline=yes --empty=create --size=auto --dry-run=no \
          --seed=00000000-0000-0000-0000-000000000001 --root="$PWD" \
          --definitions="$out/repart.d" --defer-partitions=usr-verity-sig \
          --json=short "$out/payload.raw" > partitions.json
        jq -erj 'map(.roothash) | unique | select(length == 1) | .[0]' \
          partitions.json > "$out/usrhash"
      '';
  boot = component "boot" [ pkgs.gnused ] ''
    mkdir "$out"
    hash=$(<"${partitions}/usrhash")
    [[ $hash =~ ^[a-f0-9]{64}$ ]]
    sed "s/@hash@/$hash/g" ${./ipe.in} > "$out/ipe"

    cp ${UKI.Linux} "$out/linux"
    cp ${UKI.Initrd} "$out/initrd"
    cp ${installer.initrd} "$out/installer-initrd"
    cp ${UKI.Stub} "$out/stub.efi"
    cp ${config.systemd.package}/lib/systemd/boot/efi/systemd-bootx64.efi "$out/boot.efi"
    ${pkgs.lib.optionalString config.services.fwupd.enable ''
      cp ${config.services.fwupd.package.fwupd-efi}/libexec/fwupd/efi/fwupdx64.efi "$out/"
    ''}
    cp ${config.environment.etc."os-release".source} "$out/os-release"
    echo ${UKI.Uname} > "$out/uname"
    printf '%s%s' ${cmdline UKI.Cmdline} "$hash" > "$out/cmdline"
    printf '%s%s' ${cmdline installer.cmdline} "$hash" > "$out/installer-cmdline"
  '';
in
pkgs.lib.asserts.checkAssertWarn config.assertions config.warnings (
  pkgs.symlinkJoin {
    name = "${release}-payload";
    paths = [
      partitions
      boot
    ];
    passthru = {
      inherit partitions boot;
      # Portable data only. The Nix store links in the full payload do not
      # resolve outside the builder, and an update needs no installer.
      update = pkgs.runCommand "${release}-unsigned" { } ''
        mkdir "$out"
        cp --reflink=auto ${partitions}/{payload.raw,usrhash} \
          ${boot}/{os-release,uname,cmdline,linux,initrd,stub.efi,boot.efi} "$out/"
        if [[ -f ${boot}/fwupdx64.efi ]]; then cp ${boot}/fwupdx64.efi "$out/"; fi
      '';
    };
  }
)
