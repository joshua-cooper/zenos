{ id, swapGiB }:
{ config, pkgs, ... }:
let
  inherit (config.boot.initrd.systemd) package;
  # Delay unlocking until the authenticated usr mount is available.
  afterUsr = {
    overrideStrategy = "asDropin";
    requires = [ "sysusr-usr.mount" ];
    after = [ "sysusr-usr.mount" ];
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
    services."systemd-cryptsetup@root" = afterUsr;
    services."systemd-cryptsetup@swap" = afterUsr;
    tpm2.enable = true;
    contents."/usr/lib/nvpcr".source = "${package}/lib/nvpcr";
    tpm2.pcrphases.enable = true;
    additionalUpstreamUnits = [
      "initrd-usr-fs.target"
      "veritysetup-pre.target"
      "veritysetup.target"
      "systemd-repart.service"
    ];
    storePaths = [
      "${package}/lib/systemd/systemd-veritysetup"
      "${package}/lib/systemd/system-generators/systemd-veritysetup-generator"
      "${package}/bin/systemd-repart"
    ];
    extraBin.mkswap = "${pkgs.util-linux}/bin/mkswap";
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
          GrowFileSystem = false;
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
          "${package}/bin/systemd-repart --dry-run=no --definitions=/etc/repart.d"
          "--tpm2-device=auto --tpm2-pcrs=7 --tpm2-public-key-pcrs=11 --tpm2-public-key-policyref=initrd"
          "--tpm2-public-key=/.extra/tpm2-pcr-public-key.pem"
        ])
      ];
    };
  };
  systemd.tpm2.pcrphases.enable = true;
}
