{
  pkgs,
  id,
  version,
  slotGiB,
}:
pkgs.writeShellApplication {
  name = "assemble";
  runtimeInputs = with pkgs; [
    systemd
    coreutils
    jq
    dosfstools
    mtools
  ];
  runtimeEnv = {
    name = "${id}_${version}";
    inherit slotGiB;
  };
  text = builtins.readFile ./assemble.sh;
}
