{ config, lib, ... }:
let
  accounts = [
    "passwd"
    "group"
    "shadow"
    "gshadow"
  ];
in
{
  # The signed image is already populated. Hand off directly to systemd.
  boot.uki.settings.UKI.Cmdline = toString config.boot.kernelParams;
  # Generate matching mounts for the initrd and host. Keep /etc private
  # so the password lock and machine ID never propagate back into /usr.
  boot.kernelParams = [
    "systemd.mount-extra=/usr/nix:/nix:none:bind,ro,nodev,nosuid,x-initrd.mount"
    "systemd.mount-extra=/usr/etc:/etc:none:bind,ro,nodev,nosuid,private,x-initrd.mount"
    "systemd.mount-extra=/var/lib/nixos/etc/.pwd.lock:/etc/.pwd.lock:none:bind,x-initrd.mount"
  ];
  boot.initrd.systemd = {
    root = null;
    services.initrd-find-nixos-closure.enable = false;
    services.initrd-nixos-activation.enable = false;
    # Until switch-root, modules and firmware come from the signed initrd.
    services.initrd-switch-root.preStart = ''
      echo 1 > /sys/kernel/security/ipe/policies/image/active
    '';
    services.initrd-switch-root.serviceConfig = {
      ExecStart = lib.mkForce [ ];
      EnvironmentFile = lib.mkForce [ ];
    };
    tmpfiles.settings.image = {
      "/run/booted-system".L.argument = "/run/current-system";
      "/run/current-system/sw".L.argument = "/usr";
      "/run/current-system/etc".L.argument = "/etc";
      "/run/current-system/systemd".L.argument = "/usr";
      "/run/current-system/kernel-modules".L.argument = "/usr";
      "/run/current-system/firmware".L.argument = "/usr/lib/firmware";
    };
  };

  # The filesystem tools and systemd are already in /usr. Give PID 1,
  # its generators and transient services the same static search path.
  systemd.managerEnvironment.PATH = lib.mkForce "/usr/bin:/usr/sbin";
  systemd.settings.Manager.DefaultEnvironment = "PATH=${config.systemd.managerEnvironment.PATH}";
  systemd.sysusers.enable = true;
  systemd.services.systemd-sysusers.serviceConfig.ExecStart = [
    ""
    "${config.systemd.package}/bin/systemd-sysusers --root=/var/lib/nixos /etc/sysusers.d/00-nixos.conf"
  ];
  # An empty machine-id suppresses ConditionFirstBoot. Retry interrupted
  # setup until homed has saved an identity on the encrypted volume.
  systemd.services.systemd-homed-firstboot =
    lib.mkIf (config.services.homed.enable && config.services.homed.promptOnFirstBoot)
      {
        overrideStrategy = "asDropin";
        unitConfig = {
          ConditionFirstBoot = "";
          ConditionPathExistsGlob = "!/var/lib/systemd/home/*.identity";
        };
        serviceConfig.ImportCredential = lib.mkDefault "";
      };
  environment.etc =
    lib.genAttrs accounts (name: {
      source = "/var/lib/nixos/etc/${name}";
      mode = "direct-symlink";
    })
    // {
      "systemd/generator-environment.json".enable = false;
      "systemd/system-environment-generators/env-generator".enable = false;
      # nspawn opens the lock with O_NOFOLLOW. It needs a regular file.
      ".pwd.lock" = {
        text = "";
        mode = "0600";
      };
      # PID 1 binds the firmware ID over the empty file at boot.
      machine-id.text = "";
      # hostnamed creates the file on the first edit and replaces it atomically.
      machine-info = {
        source = "/var/lib/systemd/hostnamed/machine-info";
        mode = "direct-symlink";
      };
      # The rules directory is populated on verified, read-only storage.
      "tmpfiles.d/polkit-tmpfiles.conf" = lib.mkIf config.security.polkit.enable {
        source = "/dev/null";
      };
      "tmpfiles.d/credstore.conf".text = ''
        z /run/credstore 0700 root root
        z /run/credstore.encrypted 0700 root root
      '';
    };
  # NixOS points these daemons at /etc/static when using activation.
  systemd.services.systemd-localed.serviceConfig.UnsetEnvironment =
    "SYSTEMD_ETC_LOCALE_CONF SYSTEMD_ETC_VCONSOLE_CONF";
  systemd.services.systemd-hostnamed = {
    environment.SYSTEMD_ETC_MACHINE_INFO = lib.mkForce config.environment.etc.machine-info.source;
    serviceConfig = {
      UnsetEnvironment = "SYSTEMD_ETC_HOSTNAME";
      StateDirectory = "systemd/hostnamed";
    };
  };
}
