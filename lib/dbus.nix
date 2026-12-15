{
  config,
  lib,
  pkgs,
  ...
}:
let
  bus = config.services.dbus;
  # A package can be both a desktop program and a D-Bus service. Merge
  # each directory once, preserving policy from service-only packages.
  files =
    pathsToLink:
    pkgs.buildEnv {
      name = "dbus-files";
      paths = bus.packages;
      inherit pathsToLink;
    };
in
lib.mkIf bus.enable {
  # The session bus already discovers services through XDG_DATA_DIRS.
  system.build.dbusShare = pkgs.buildEnv {
    name = "system-share";
    paths = [
      config.system.path
      (files [ "/share/dbus-1/services" ])
    ];
    pathsToLink = [ "/share" ];
  };
  environment.etc."dbus-1".source = lib.mkForce (
    pkgs.makeDBusConf.override {
      inherit (bus) apparmor;
      dbus = bus.dbusPackage;
      suidHelper = "${config.security.wrapperDir}/dbus-daemon-launch-helper";
      serviceDirectories = [
        (files [
          "/etc/dbus-1"
          "/share/dbus-1/session.d"
          "/share/dbus-1/system.d"
          "/share/dbus-1/system-services"
        ])
      ];
    }
  );
}
