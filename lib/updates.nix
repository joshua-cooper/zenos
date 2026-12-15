{ id }:
{
  config,
  lib,
  pkgs,
  ...
}:
let
  # An explicit source keeps local releases usable before there is a server.
  transfer = pattern: target: {
    Transfer.ProtectVersion = "%A";
    Source = {
      Type = "regular-file";
      Path = "/";
      PathRelativeTo = "explicit";
      MatchPattern = "${id}_@v.${pattern}";
    };
    Target = target;
  };
  partition =
    type: suffix:
    transfer "${type}.@u.raw" {
      Type = "partition";
      Path = "auto";
      MatchPartitionType = type;
      MatchPattern = "${id}_@v${suffix}";
      PartitionFlags = 0;
      ReadOnly = true;
    };
  entries = {
    "10-signature" = partition "usr-x86-64-verity-sig" "_verity_sig";
    "20-hash" = partition "usr-x86-64-verity" "_verity";
    "30-usr" = partition "usr-x86-64" "";
    "40-uki" = transfer "efi" {
      Type = "regular-file";
      Path = "/EFI/Linux";
      PathRelativeTo = "boot";
      MatchPattern = "${id}_@v+@l-@d.efi ${id}_@v+@l.efi ${id}_@v.efi";
      Mode = "0600";
      TriesLeft = 3;
      TriesDone = 0;
      InstancesMax = 2;
    };
  };
  ini = pkgs.formats.ini { };
in
{
  environment.etc = lib.mapAttrs' (
    name: entry:
    lib.nameValuePair "sysupdate.d/${name}.transfer" {
      source = ini.generate "${name}.transfer" entry;
    }
  ) entries;
  environment.systemPackages = [
    (pkgs.writeShellScriptBin "systemd-sysupdate" ''
      exec ${config.systemd.package}/lib/systemd/systemd-sysupdate "$@"
    '')
  ];
}
