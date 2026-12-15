{
  pkgs,
  release,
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
    name = release;
    inherit slotGiB;
  };
  text = builtins.readFile ./assemble.sh;
}
