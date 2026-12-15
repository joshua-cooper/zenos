{
  pkgs,
  id,
  version,
  slotGiB,
}:
pkgs.writeShellApplication {
  name = "assemble";
  runtimeInputs = with pkgs; [
    (import ./stage.nix { inherit pkgs; })
    systemd
    coreutils
    dosfstools
    mtools
  ];
  runtimeEnv = {
    name = "${id}_${version}";
    inherit slotGiB;
  };
  text = builtins.readFile ./assemble.sh;
}
