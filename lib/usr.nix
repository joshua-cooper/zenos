{ config, pkgs }:
let
  inherit (pkgs) lib;
  etc = lib.filter (e: e.enable) (lib.attrValues config.environment.etc);
  root = name: name == "root" || name == "+0";
  entry =
    e:
    assert lib.assertMsg (root e.user && root e.group) "/etc/${e.target} must be owned by root";
    lib.nameValuePair "etc/${e.target}" { inherit (e) source mode; };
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
    builtins.toJSON (
      lib.mapAttrs (_: source: { inherit source; }) paths // lib.listToAttrs (map entry etc)
    )
  );
  closure = pkgs.closureInfo { rootPaths = [ layout ] ++ config.system.extraDependencies; };
in
"${pkgs.python3}/bin/python3 ${./usr.py} ${closure}/store-paths ${layout}"
