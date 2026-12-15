{ id, swapGiB }:
{ config, pkgs, ... }:
let
  inherit (config.boot.initrd.systemd) package;
  # A reset replaces both partitions. Order after repart without tying
  # the LUKS mappings to the lifetime of this initrd-only service.
  unlock = {
    overrideStrategy = "asDropin";
    requires = [ "sysusr-usr.mount" ];
    after = [
      "sysusr-usr.mount"
      "systemd-repart.service"
    ];
  };
  state = type: format: extra: {
    Partition = {
      Type = type;
      Label = "${id}-${type}";
      Format = format;
      FactoryReset = true;
      SizeMinBytes = "1G";
    }
    // extra;
  };
  ini = pkgs.formats.ini { };
  swapSize = "${toString swapGiB}G";
in
{
  # systemd 262 checks the reset flag on root but not on swap. Wait for
  # systemd-factory-reset-complete to retrigger the replacement device.
  boot.initrd.services.udev.packages = [
    (pkgs.writeTextFile {
      name = "luks-factory-reset";
      destination = "/etc/udev/rules.d/89-luks-factory-reset.rules";
      text = ''
        ENV{DEVTYPE}=="partition", ENV{ID_FS_TYPE}=="crypto_LUKS", IMPORT{builtin}="factory_reset status"
      '';
    })
  ];
  # Open swap before the signed enter-initrd policy expires.
  boot.initrd.luks.devices.swap = {
    device = "/dev/disk/by-designator/swap-luks";
    crypttabExtraOpts = [
      "tpm2-device=auto"
      "headless"
      "x-initrd.attach"
    ];
  };
  boot.initrd.systemd = {
    services."systemd-cryptsetup@root" = unlock;
    services."systemd-cryptsetup@swap" = unlock;
    services.systemd-factory-reset-complete = {
      overrideStrategy = "asDropin";
      requires = [ "systemd-repart.service" ];
    };
    tpm2.enable = true;
    contents."/usr/lib/nvpcr".source = "${package}/lib/nvpcr";
    tpm2.pcrphases.enable = true;
    # An uninitialized machine-id is nonempty. Use the persisted sysusers
    # database as the first boot indicator for this initrd wizard.
    services.systemd-cryptenroll-firstboot = {
      wantedBy = [ "initrd.target" ];
      unitConfig = {
        ConditionFileNotEmpty = [
          ""
          "!/sysroot/var/lib/nixos/etc/passwd"
        ];
        ConditionPathIsEncrypted = "/sysroot/var";
      };
    };
    sockets.systemd-mute-console.wantedBy = [ "sockets.target" ];
    additionalUpstreamUnits = [
      "initrd-usr-fs.target"
      "veritysetup-pre.target"
      "veritysetup.target"
      "systemd-repart.service"
      "systemd-cryptenroll-firstboot.service"
      "systemd-mute-console.socket"
      "systemd-mute-console@.service"
    ];
    storePaths = [
      "${package}/lib/systemd/systemd-veritysetup"
      "${package}/lib/systemd/system-generators/systemd-veritysetup-generator"
      "${package}/bin/systemd-repart"
    ];
    extraBin.mkswap = "${pkgs.util-linux}/bin/mkswap";
    contents."/etc/factory/machine-id".text = "uninitialized\n";
    contents."/etc/repart.d".source = pkgs.linkFarm "state.d" {
      "50-swap.conf" = ini.generate "swap.conf" (
        state "swap" "swap" {
          Encrypt = "tpm2";
          SizeMinBytes = swapSize;
          SizeMaxBytes = swapSize;
        }
      );
      "60-root.conf" = ini.generate "root.conf" (
        state "root" "btrfs" {
          Encrypt = "tpm2";
          Weight = 1000;
          CopyFiles = "/etc/factory/machine-id:/var/lib/nixos/machine-id";
          MakeDirectories = "/var/log/journal";
        }
      );
      "70-home.conf" = ini.generate "home.conf" (
        state "home" "btrfs" {
          Weight = 2000;
        }
      );
    };
    services.systemd-repart = {
      unitConfig.AssertSecurity = [
        "uefi-secureboot"
        "measured-os"
      ];
      requiredBy = [ "initrd.target" ];
      requires = [ "sysusr-usr.mount" ];
      after = [
        "sysusr-usr.mount"
        "systemd-pcrphase-initrd.service"
      ];
      before = [ "sysroot.mount" ];
      environment.TMPDIR = "/tmp";
      serviceConfig.ExecStart = [
        ""
        (builtins.concatStringsSep " " [
          "${package}/bin/systemd-repart --dry-run=no --definitions=/etc/repart.d --copy-source=/"
          "--tpm2-device=auto --tpm2-pcrs=7 --tpm2-public-key-pcrs=11 --tpm2-public-key-policyref=initrd"
          "--tpm2-public-key=/.extra/tpm2-pcr-public-key.pem"
        ])
      ];
    };
  };
  # Root is formatted at full size. Only home can grow into trailing space.
  systemd.services.systemd-growfs-root.enable = false;
  systemd.tpm2.pcrphases.enable = true;
}
