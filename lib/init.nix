{ config, lib, ... }:
let
  bind = source: target: options: mount: {
    what = "/sysroot${source}";
    where = "/sysroot${target}";
    type = "none";
    inherit options;
    requiredBy = [ "initrd-fs.target" ];
    before = [ "initrd-fs.target" ];
    requires = [ mount ];
    after = [ mount ];
    unitConfig.DefaultDependencies = false;
  };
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
  boot.initrd.systemd = {
    root = null;
    services.initrd-find-nixos-closure.enable = false;
    services.initrd-nixos-activation.enable = false;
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
    mounts = [
      (bind "/usr/nix" "/nix" "bind,ro,nodev,nosuid" "sysroot-usr.mount")
      # Keep the writable lock mount out of /usr and volatile containers.
      (bind "/usr/etc" "/etc" "bind,ro,nodev,nosuid,private" "sysroot-usr.mount")
      (bind "/var/lib/nixos/etc/.pwd.lock" "/etc/.pwd.lock" "bind" "sysroot-etc.mount")
    ];
  };

  systemd.sysusers.enable = true;
  systemd.services.systemd-sysusers.serviceConfig.ExecStart = [
    ""
    "${config.systemd.package}/bin/systemd-sysusers --root=/var/lib/nixos /etc/sysusers.d/00-nixos.conf"
  ];
  environment.etc =
    lib.genAttrs accounts (name: {
      source = "/var/lib/nixos/etc/${name}";
      mode = "direct-symlink";
    })
    // {
      # nspawn opens the lock with O_NOFOLLOW. It needs a regular file.
      ".pwd.lock" = {
        text = "";
        mode = "0600";
      };
      machine-id = {
        source = "/var/lib/nixos/machine-id";
        mode = "direct-symlink";
      };
      "tmpfiles.d/credstore.conf".text = ''
        z /run/credstore 0700 root root
        z /run/credstore.encrypted 0700 root root
      '';
    };
  # /etc itself stays read-only. Commit the ID on the state filesystem.
  systemd.services.systemd-machine-id-commit.unitConfig = {
    ConditionFirstBoot = [
      ""
      "true"
    ];
    ConditionPathIsMountPoint = "/var/lib/nixos/machine-id";
  };
  # NixOS points these daemons at /etc/static when using activation.
  systemd.services.systemd-localed.serviceConfig.UnsetEnvironment =
    "SYSTEMD_ETC_LOCALE_CONF SYSTEMD_ETC_VCONSOLE_CONF";
  systemd.services.systemd-hostnamed.serviceConfig.UnsetEnvironment =
    "SYSTEMD_ETC_HOSTNAME SYSTEMD_ETC_MACHINE_INFO";
}
