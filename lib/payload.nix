{
  pkgs,
  config,
  id,
  version,
}:
let
  inherit (config.system.build) toplevel;
  closure = pkgs.closureInfo { rootPaths = [ toplevel ]; };
  release = "${id}_${version}";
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
    nativeBuildInputs = with pkgs; [
      systemd
      erofs-utils
      jq
    ];
    passthru = { inherit definitions; };
  }
  ''
    mkdir -p tree/lib tree/share "$out"
    cp -L ${toplevel}/etc/os-release tree/lib/
    ln -s ${config.systemd.package}/lib/nvpcr tree/lib/nvpcr
    cp -as ${config.system.path}/bin tree/bin
    ln -s bin tree/sbin
    ln -s ${config.systemd.package}/share/factory tree/share/factory
    tar --mtime=@1 --sort=name -cf - -C tree . -C / -T ${closure}/store-paths |
      mkfs.erofs --tar=f --all-root -T 1 -U 00000000-0000-0000-0000-000000000000 \
        -zzstd usr.raw

    systemd-repart --offline=yes --empty=create --size=auto --dry-run=no \
      --seed=00000000-0000-0000-0000-000000000001 --root="$PWD" \
      --definitions=${definitions} --defer-partitions=usr-verity-sig \
      --json=short "$out/payload.raw" > "$out/partitions.json"
    jq -erj 'map(.roothash) | unique | select(length == 1) | .[0]' \
      "$out/partitions.json" > "$out/usrhash"
    test "$(wc -c < "$out/usrhash")" = 64
  ''
