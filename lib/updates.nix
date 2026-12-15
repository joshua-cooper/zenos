{ id }:
{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (config.systemd) package;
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
  # These public files are authenticated by the running UKI.
  boot.initrd.systemd.tmpfiles.settings."image" = {
    "/run/image/db.crt".C.argument = "/db.crt";
    "/run/image/verity.crt".C.argument = "/etc/verity.d/release.crt";
    "/run/image/pcr.pem".C.argument = "/.extra/tpm2-pcr-public-key.pem";
    "/run/image/efi/systemd-bootx64.efi.signed".C.argument = "/BOOTX64.EFI";
  };

  # A failed boot must leave systemd-boot's attempt counter in place.
  systemd.additionalUpstreamSystemUnits = [ "systemd-boot-check-no-failures.service" ];
  systemd.services.systemd-boot-check-no-failures.requiredBy = [ "boot-complete.target" ];
  systemd.services.systemd-bless-boot.serviceConfig = {
    # Expose only the signed binary to bootctl in this service's namespace.
    BindReadOnlyPaths = "/run/image/efi:${package}/lib/systemd/boot/efi";
    ExecStartPost = [
      "${config.system.build.imagePolicy}/bin/image-policy"
      "${package}/bin/bootctl --variables=no --graceful update"
    ];
  };

  environment.etc = lib.mapAttrs' (
    name: entry:
    lib.nameValuePair "sysupdate.d/${name}.transfer" {
      source = ini.generate "${name}.transfer" entry;
    }
  ) entries;
  environment.systemPackages = [
    (pkgs.writeShellApplication {
      name = "image-update";
      runtimeInputs = [
        (import ./stage.nix { inherit pkgs; })
        config.system.build.imagePolicy
        package
        pkgs.coreutils
        pkgs.diffutils
        pkgs.sbsigntool
        pkgs.util-linux
      ];
      runtimeEnv = {
        inherit id;
        current = config.system.image.version;
        sysupdate = "${package}/lib/systemd/systemd-sysupdate";
      };
      text = builtins.readFile ./update.sh;
    })
  ];
}
