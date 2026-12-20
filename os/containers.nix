{ config, pkgs, ... }:
let
  inherit (config.systemd) package;
  path = "PATH=${config.systemd.managerEnvironment.PATH}";
  servicePath = pkgs.writeText "path.conf" ''
    [Manager]
    DefaultEnvironment=${path}
  '';
  bus = pkgs.makeDBusConf.override {
    apparmor = "disabled";
    suidHelper = "/bin/false";
    serviceDirectories = [ package ];
  };
  # pam_unix runs this helper with a clean environment. Expose systemd's
  # shadow database to it for --bind-user, without installing setuid files.
  checkPassword = pkgs.writeShellScript "unix_chkpwd" ''
    export LD_LIBRARY_PATH=${package}/lib
    exec ${config.security.pam.package}/bin/unix_chkpwd "$@"
  '';
  # Bound accounts authenticate against the host record. The container
  # must not change its password or require a second homed daemon.
  login = pkgs.writeText "login" ''
    auth     required pam_unix.so
    account  required pam_nologin.so
    account  required pam_unix.so
    password required pam_deny.so
    session  required pam_unix.so
    session  required ${package}/lib/security/pam_systemd.so
  '';
  # Use vendor defaults in place of host accounts and hardware units.
  defaults = pkgs.linkFarm "volatile-defaults" {
    "os-release" = config.environment.etc."os-release".source;
    "systemd/systemd" = "${package}/lib/systemd/systemd";
    "systemd/system.conf.d/10-path.conf" = servicePath;
    "systemd/user.conf.d/10-path.conf" = servicePath;
    "systemd/system/dbus.service.d/nss.conf" = pkgs.writeText "nss.conf" ''
      [Service]
      Environment=LD_LIBRARY_PATH=${package}/lib
    '';
    "systemd/system/nscd.service" =
      pkgs.writeText "nscd.service"
        config.systemd.units."nscd.service".text;
    "systemd/system-preset/00-volatile.preset" = pkgs.writeText "volatile.preset" ''
      enable systemd-userdbd.socket
      enable nscd.service
      disable *
    '';
    "sysusers.d/dbus.conf" = "${pkgs.dbus}/lib/sysusers.d/dbus.conf";
    "sysusers.d/nscd.conf" = pkgs.writeText "nscd.conf" "u nscd -";
    "tmpfiles.d/volatile.conf" = pkgs.writeText "volatile.conf" ''
      L /etc/dbus-1 - - - - ${bus}
      L /etc/pam.d/login - - - - ${login}
      L /etc/pam.d/systemd-user - - - - ${login}
      L /etc/zoneinfo - - - - ${pkgs.tzdata}/share/zoneinfo
      L /run/wrappers/bin/unix_chkpwd - - - - ${checkPassword}
      L /run/current-system/sw - - - - /usr
    '';
  };
  vendor = pkgs.symlinkJoin {
    name = "container-lib";
    paths = [
      defaults
      "${package}/example"
      "${pkgs.dbus}/etc"
    ];
  };
in
{
  # The kernel-specific build includes the BPF programs for managed user
  # namespaces and mounting layered OCI images in them.
  systemd.package = config.boot.kernelPackages.systemd;
  # Prefer the desktop under contention while letting builds use idle capacity.
  systemd.slices.machine = {
    overrideStrategy = "asDropin";
    sliceConfig = {
      CPUWeight = 10;
      IOWeight = 10;
    };
  };
  # tmpfiles seeds the volatile /etc, including nsswitch.conf.
  environment.pathsToLink = [ "/share/factory" ];
  systemd.additionalUpstreamSystemUnits = [
    "systemd-nsresourced.service"
    "systemd-nsresourced.socket"
    "systemd-mountfsd.service"
    "systemd-mountfsd.socket"
  ];
  systemd.sockets.systemd-nsresourced.wantedBy = [ "sockets.target" ];
  systemd.sockets.systemd-mountfsd.wantedBy = [ "sockets.target" ];

  systemd.nspawn.volatile.settings = {
    Exec = {
      PrivateUsers = "pick";
      Environment = path;
      LinkJournal = "no";
      Timezone = "bind";
    };
    Files = {
      Volatile = true;
      BindReadOnly = [
        "/usr/nix:/nix"
        "${vendor}:/usr/lib"
        "/etc/ssl/certs"
      ];
    };
  };
}
