{ id, sizes }:
{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (config.systemd) package;
  stage = import ./stage.nix { inherit pkgs sizes; };
  pending = "image-pending/${config.system.image.version}";
  verify = "${pkgs.cryptsetup}/bin/veritysetup verify /dev/disk/by-designator/usr-verity-data /dev/disk/by-designator/usr-verity --root-hash-file=/run/image/usrhash";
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
      # Set GPT bit 60 directly. In systemd 262 the temporary pending
      # partition type does not recognize the ReadOnly= shorthand.
      PartitionFlags = "0x1000000000000000";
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
    "/run/image/alternate".C.argument = "/alternate";
    "/run/image/usrhash".C.argument = "/etc/verity.d/usrhash";
    # A user can authenticate update metadata without access to the ESP.
    "/run/image/verity.crt".C = {
      argument = "/etc/verity.d/release.crt";
      mode = "0444";
    };
    "/run/image/pcr.pem".C.argument = "/.extra/tpm2-pcr-public-key.pem";
    "/run/image/efi/systemd-bootx64.efi.signed".C.argument = "/BOOTX64.EFI";
  };

  # A failed boot must leave systemd-boot's attempt counter in place.
  systemd.additionalUpstreamSystemUnits = [ "systemd-boot-check-no-failures.service" ];
  systemd.services.systemd-boot-check-no-failures.requiredBy = [ "boot-complete.target" ];
  # The bless generator only runs its service for a counted boot. Remember
  # unfinished work across a power cut after the entry has been renamed.
  systemd.services.systemd-bless-boot.serviceConfig = {
    StateDirectory = pending;
    ExecStartPre = [
      config.system.build.imageVerifyEFI
      # Include blocks that normal startup never reads.
      verify
      "${pkgs.coreutils}/bin/sync -f /var/lib/${pending}"
    ];
  };
  systemd.services.image-commit = {
    description = "Commit the booted image";
    wantedBy = [ "basic.target" ];
    requires = [ "boot-complete.target" ];
    after = [
      "boot-complete.target"
      "systemd-bless-boot.service"
    ];
    before = [ "shutdown.target" ];
    conflicts = [ "shutdown.target" ];
    unitConfig = {
      DefaultDependencies = false;
      ConditionPathExists = [ "/var/lib/${pending}" ];
    };
    serviceConfig = {
      Type = "oneshot";
      # Only expose a boot manager authenticated by this UKI to bootctl.
      BindReadOnlyPaths = "/run/image/efi:${package}/lib/systemd/boot/efi";
    };
    script = ''
      exec 9>/run/image/update.lock
      ${pkgs.util-linux}/bin/flock -w 60 9
      # StateDirectory is created even if verification or blessing fails.
      case $(${package}/lib/systemd/systemd-bless-boot status) in
        good) ;;
        # The previous boot renamed the entry. Recheck the disk before
        # retiring the fallback, since this boot skipped blessing.
        clean) ${verify} ;;
        *) echo "Boot entry not accepted. Retaining the previous TPM policy." >&2; exit 1 ;;
      esac
      ${config.system.build.imagePolicy}/bin/image-policy
      ${package}/bin/bootctl --variables=no --graceful update
      sync -f /boot
      rmdir /var/lib/${pending}
    '';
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
      runtimeInputs = stage.inputs ++ [
        config.system.build.imagePolicy
        package
        pkgs.diffutils
        pkgs.cryptsetup
        pkgs.sbsigntool
        pkgs.util-linux
      ];
      runtimeEnv = {
        inherit id;
        current = config.system.image.version;
        sysupdate = "${package}/lib/systemd/systemd-sysupdate";
      };
      text = stage.script + builtins.readFile ./update.sh;
    })
  ];
}
