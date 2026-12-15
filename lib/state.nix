{ id, swapGiB }:
{ config, pkgs, ... }:
let
  inherit (config.boot.initrd.systemd) package;
  tpmOptions = builtins.concatStringsSep " " [
    "--tpm2-device=auto --tpm2-pcrs=7:sha256+12:sha256+13:sha256"
    "--tpm2-public-key-pcrs=11 --tpm2-public-key-policyref=initrd"
  ];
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
  ini = pkgs.formats.ini { listsAsDuplicateKeys = true; };
  swapSize = "${toString swapGiB}G";
  swapKey = "/var/lib/cryptsetup-keys.d/swap.key";
  seed = pkgs.writeShellScript "state-seed" ''
    set -e
    echo uninitialized > /run/repart/machine-id
    umask 077
    : > /run/repart/pwd.lock
    exec ${pkgs.openssl}/bin/openssl rand -out /run/repart/swap.key 64
  '';
in
{
  imports = [ (import ./policy.nix { inherit tpmOptions; }) ];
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
  # Root protects the swap key so that one recovery key restores both.
  boot.initrd.luks.devices.swap = {
    device = "/dev/disk/by-designator/swap-luks";
    keyFile = "/sysroot${swapKey}";
    crypttabExtraOpts = [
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
      seed
      "${package}/lib/systemd/systemd-veritysetup"
      "${package}/lib/systemd/system-generators/systemd-veritysetup-generator"
      "${package}/bin/systemd-repart"
      # cryptenroll loads its passphrase checker at runtime.
      "${pkgs.libpwquality.lib}/lib/libpwquality.so.1"
      "${pkgs.lib.getLib pkgs.cracklib}/share/cracklib"
    ];
    extraBin.mkswap = "${pkgs.util-linux}/bin/mkswap";
    contents."/etc/repart.d".source = pkgs.linkFarm "state.d" {
      "50-swap.conf" = ini.generate "swap.conf" (
        state "swap" "swap" {
          Encrypt = "key-file";
          EncryptKDF = "minimal";
          SizeMinBytes = swapSize;
          SizeMaxBytes = swapSize;
        }
      );
      "60-root.conf" = ini.generate "root.conf" (
        state "root" "btrfs" {
          Encrypt = "tpm2";
          Weight = 1000;
          CopyFiles = [
            "/machine-id:/var/lib/nixos/machine-id"
            "/pwd.lock:/var/lib/nixos/etc/.pwd.lock"
            "/swap.key:${swapKey}"
          ];
          MakeSymlinks = "/bin:usr/bin";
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
        "systemd-pcrosseparator.service"
      ];
      before = [ "sysroot.mount" ];
      environment.TMPDIR = "/tmp";
      # Only newly formatted volumes consume this seed. The private
      # runtime directory disappears on switch-root.
      serviceConfig.RuntimeDirectory = "repart";
      serviceConfig.RuntimeDirectoryMode = "0700";
      serviceConfig.ExecStartPre = seed;
      serviceConfig.ExecStart = [
        ""
        (builtins.concatStringsSep " " [
          "${package}/bin/systemd-repart --dry-run=no --definitions=/etc/repart.d --copy-source=/run/repart --key-file=/run/repart/swap.key"
          tpmOptions
          "--tpm2-pcrlock=/run/systemd/pcrlock.json"
          "--tpm2-public-key=/.extra/tpm2-pcr-public-key.pem"
        ])
      ];
    };
  };
  # Root is formatted at full size. Only home can grow into trailing space.
  systemd.services.systemd-growfs-root.enable = false;
  # The unencrypted outer filesystem only stores home images. homed
  # mounts each decrypted user filesystem separately with exec enabled.
  systemd.units."home.mount" = {
    overrideStrategy = "asDropin";
    text = ''
      [Mount]
      Options=nodev,nosuid,noexec
    '';
  };
}
