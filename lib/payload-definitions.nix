{ pkgs, release }:
let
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
in
pkgs.linkFarm "payload.d" {
  "10-usr.conf" = partition "usr" "data" "" "CopyBlocks=/usr.raw";
  "20-hash.conf" = partition "usr-verity" "hash" "_verity" "Minimize=best";
  "30-signature.conf" = partition "usr-verity-sig" "signature" "_verity_sig" "";
}
