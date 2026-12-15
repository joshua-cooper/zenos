{
  pkgs,
  config,
  release,
  slotGiB,
}:
let
  inherit (config.system.build) toplevel;
  inherit (config.boot.uki.settings) UKI;
  closure = pkgs.closureInfo { rootPaths = [ toplevel ]; };
  partition =
    type: role: suffix: extra:
    pkgs.writeText "${type}.conf" ''
      [Partition]
      Type=${type}
      Label=${release}${suffix}
      Verity=${role}
      VerityMatchKey=usr
      SplitName=%t.%U
      ${extra}
    '';
  definitions = pkgs.linkFarm "payload.d" {
    "10-usr.conf" = partition "usr" "data" "" "CopyBlocks=/usr.raw";
    "20-hash.conf" = partition "usr-verity" "hash" "_verity" "Minimize=best";
    "30-signature.conf" = partition "usr-verity-sig" "signature" "_verity_sig" "";
  };
in
pkgs.runCommand "${release}-payload"
  {
    # This is a complete image. Store paths inside it are for the target,
    # just as in Nixpkgs' repart and initrd builders.
    __structuredAttrs = true;
    unsafeDiscardReferences.out = true;
    nativeBuildInputs = with pkgs; [
      systemd
      erofs-utils
      jq
    ];
  }
  ''
    mkdir -p tree/lib tree/share "$out/repart.d"
    cp -L ${toplevel}/etc/os-release tree/lib/
    ln -s ${config.systemd.package}/lib/nvpcr tree/lib/nvpcr
    cp -as ${config.system.path}/bin tree/bin
    ln -s bin tree/sbin
    ln -s ${config.systemd.package}/share/factory tree/share/factory
    tar --mtime=@1 --sort=name -cf - -C tree . -C / -T ${closure}/store-paths |
      mkfs.erofs --tar=f --all-root -T 1 -U 00000000-0000-0000-0000-000000000000 \
        -zzstd usr.raw

    if (( $(stat -c %s usr.raw) > ${toString slotGiB} * 1024**3 )); then
      echo "The compressed usr filesystem exceeds slotGiB" >&2
      exit 1
    fi
    cp -L ${definitions}/*.conf "$out/repart.d/"
    systemd-repart --offline=yes --empty=create --size=auto --dry-run=no \
      --seed=00000000-0000-0000-0000-000000000001 --root="$PWD" \
      --definitions="$out/repart.d" --defer-partitions=usr-verity-sig \
      --json=short "$out/payload.raw" > partitions.json
    jq -erj 'map(.roothash) | unique | select(length == 1) | .[0]' \
      partitions.json > "$out/usrhash"
    test "$(wc -c < "$out/usrhash")" = 64

    cp ${UKI.Linux} "$out/linux"
    cp ${UKI.Initrd} "$out/initrd"
    cp ${UKI.Stub} "$out/stub.efi"
    cp ${config.systemd.package}/lib/systemd/boot/efi/systemd-bootx64.efi "$out/boot.efi"
    cp tree/lib/os-release "$out/os-release"
    echo ${UKI.Uname} > "$out/uname"
    printf '%s rd.usrhash=%s rd.systemd.verity_usr_options=tpm2-measure-nvpcr=yes' \
      ${pkgs.lib.escapeShellArg UKI.Cmdline} "$(<"$out/usrhash")" > "$out/cmdline"
  ''
