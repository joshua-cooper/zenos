{
  id,
  sizes,
  swapGiB,
}:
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
    }
    // extra;
  };
  ini = pkgs.formats.ini { listsAsDuplicateKeys = true; };
  swapSize = "${toString swapGiB}G";
  swapDevice = "/dev/disk/by-designator/swap-luks";
  swapKey = "/lib/cryptsetup-keys.d/swap.key";
  seed = pkgs.writeShellScript "state-seed" ''
    set -euo pipefail
    # Preserve the existing geometry. During provisioning accept only a
    # decimal size from the ESP, never a configuration or command line.
    size=
    if [[ -b ${swapDevice} ]]; then
      size=$(${pkgs.util-linux}/bin/blockdev --getsize64 ${swapDevice})
    elif [[ -f /efi/loader/swap-gib ]]; then
      if ! IFS= read -r -n 6 size < /efi/loader/swap-gib || ! [[ $size =~ ^[1-9][0-9]{0,4}$ ]]; then
        echo "Invalid swap size in /efi/loader/swap-gib" >&2
        exit 1
      fi
      size+=G
    fi
    if [[ $size ]]; then
      printf '[Partition]\nSizeMinBytes=%s\nSizeMaxBytes=%s\n' "$size" "$size" \
        > /run/repart.d/50-swap.conf.d/size.conf
    fi
    umask 077
    : > /run/repart/pwd.lock
    exec ${pkgs.openssl}/bin/openssl rand -out /run/repart/swap.key 64
  '';
in
{
  imports = [ (import ./policy.nix { inherit tpmOptions; }) ];
  boot.initrd.availableKernelModules = [
    "vfat"
    "nls_cp437"
    "nls_iso8859_1"
  ];
  # systemd 262 omits the reset check for var and swap. Wait for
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
  # /var protects the swap key so that one recovery key restores both.
  boot.initrd.luks.devices.var = {
    device = "/dev/disk/by-designator/var-luks";
    crypttabExtraOpts = [
      "x-initrd.attach"
      "tpm2-device=auto"
      "tpm2-measure-pcr=yes"
      "tpm2-measure-keyslot-nvpcr=yes"
    ];
  };
  boot.initrd.luks.devices.swap = {
    device = swapDevice;
    keyFile = "/sysroot/var${swapKey}";
    crypttabExtraOpts = [
      "headless"
      "x-initrd.attach"
    ];
  };
  boot.kernelParams = [
    "systemd.mount-extra=/dev/mapper/var:/var:btrfs:nodev,nosuid,x-initrd.mount"
  ];
  boot.initrd.systemd = {
    mounts = [
      {
        what = "/dev/disk/by-designator/esp";
        where = "/efi";
        type = "vfat";
        options = "nodev,nosuid,noexec,nosymfollow,umask=0077";
        requires = [ "sysusr-usr.mount" ];
        after = [ "sysusr-usr.mount" ];
        unitConfig = {
          DefaultDependencies = false;
          StopWhenUnneeded = true;
        };
      }
    ];
    services."systemd-cryptsetup@var" = unlock;
    services."systemd-cryptsetup@swap" = unlock;
    services.systemd-factory-reset-complete = {
      overrideStrategy = "asDropin";
      requires = [ "systemd-repart.service" ];
    };
    # The machine-id file in the image is always empty. Check the
    # persistent sysusers database to distinguish first boot.
    services.systemd-cryptenroll-firstboot = {
      wantedBy = [ "initrd.target" ];
      unitConfig.ConditionFileNotEmpty = [
        ""
        "!/sysroot/var/lib/nixos/etc/passwd"
      ];
    };
    sockets.systemd-mute-console.wantedBy = [ "sockets.target" ];
    additionalUpstreamUnits = [
      "systemd-repart.service"
      "systemd-cryptenroll-firstboot.service"
      "systemd-mute-console.socket"
      "systemd-mute-console@.service"
    ];
    storePaths = [
      seed
      "${pkgs.util-linux}/bin/blockdev"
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
      "60-var.conf" = ini.generate "var.conf" (
        state "var" "btrfs" {
          Encrypt = "tpm2";
          SizeMinBytes = "${toString sizes.var}M";
          Weight = 1000;
          CopyFiles = [
            "/systemd/pcrlock.json:/lib/systemd/pcrlock.json"
            "/repart/pwd.lock:/lib/nixos/etc/.pwd.lock"
            "/repart/swap.key:${swapKey}"
          ];
          MakeDirectories = "/log/journal";
        }
      );
      "70-home.conf" = ini.generate "home.conf" (
        state "home" "btrfs" {
          SizeMinBytes = "${toString sizes.home}M";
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
      requires = [ "efi.mount" ];
      after = [
        "efi.mount"
        "systemd-pcrphase-initrd.service"
        "systemd-pcrosseparator.service"
      ];
      before = [ "sysroot.mount" ];
      environment.TMPDIR = "/tmp";
      # Only newly formatted volumes consume this seed. The private
      # runtime directory disappears on switch-root.
      serviceConfig.RuntimeDirectory = [
        "repart"
        "repart.d/50-swap.conf.d"
      ];
      serviceConfig.RuntimeDirectoryMode = "0700";
      serviceConfig.ExecStartPre = seed;
      # DPS requires the var partition UUID to derive from the machine ID.
      # The initrd already knows it, while the image has an empty file.
      serviceConfig.ExecStart = [
        ""
        (builtins.concatStringsSep " " [
          "${package}/bin/systemd-repart --seed=%m --dry-run=no --definitions=/etc/repart.d --definitions=/run/repart.d"
          "--copy-source=/run --key-file=/run/repart/swap.key"
          tpmOptions
          "--tpm2-pcrlock=/run/systemd/pcrlock.json"
          "--tpm2-public-key=/.extra/tpm2-pcr-public-key.pem"
        ])
      ];
    };
  };
  # Unmount both consumers before closing the mapping on shutdown.
  systemd.services."systemd-cryptsetup@var" = {
    overrideStrategy = "asDropin";
    before = [
      "var.mount"
      "etc-.pwd.lock.mount"
    ];
  };
  # repart sets the grow flag even though /var already fills its partition.
  # Only the home pool can grow into trailing space.
  systemd.services."systemd-growfs@var".enable = false;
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
