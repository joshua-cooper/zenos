{ config, pkgs }:
let
  inherit (pkgs) lib;
  enabled = lib.filter (e: e.enable) (lib.attrValues config.environment.etc);
  etc = lib.groupBy (e: "etc/${e.target}") enabled;
  root = name: name == "root" || name == "+0";
  entry =
    path: entries:
    let
      e = builtins.head entries;
    in
    assert lib.assertMsg (lib.path.subpath.normalise path == "./${path}") "Invalid image path /${path}";
    assert lib.assertMsg (builtins.length entries == 1) "Multiple entries target /${path}";
    assert lib.assertMsg (root e.user && root e.group) "/${path} must be owned by root";
    {
      inherit (e) source mode;
    };
  paths = {
    bin = "${config.system.path}/bin";
    sbin = "${config.system.path}/sbin";
    share = "${config.system.build.dbusShare or config.system.path}/share";
    lib = "${config.system.path}/lib";
    "lib/modules" = "${config.system.modulesTree}/lib/modules";
    "lib/firmware" = "${config.hardware.firmware}/lib/firmware";
    "lib/os-release" = config.environment.etc."os-release".source;
  };
  # The manifest is also the root of the runtime closure. No boot files
  # or NixOS activation machinery need to be included a second time.
  layout = pkgs.writeText "usr.json" (
    builtins.toJSON (lib.mapAttrs (_: source: { inherit source; }) paths // lib.mapAttrs entry etc)
  );
  closure = pkgs.closureInfo { rootPaths = [ layout ] ++ config.system.extraDependencies; };
in
"${pkgs.python3}/bin/python3 ${./usr.py} ${closure}/store-paths ${layout}"
