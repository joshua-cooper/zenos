{
  pkgs,
  assemble,
  sizes,
  swapGiB,
}:
pkgs.writeShellApplication {
  name = "install-image";
  runtimeInputs = with pkgs; [
    assemble
    coreutils
    jq
    systemd
    util-linux
  ];
  runtimeEnv.minimumMiB = sizes.minimum;
  text = builtins.readFile ./target.sh + ''
    if (( EUID || $# < 3 || $# > 4 )); then
      echo "Run as root: install-image CERT RELEASE WHOLE-DISK [SWAP-GIB]" >&2
      exit 1
    fi
    select_disk "$3"
    work=$(mktemp -d)
    trap 'rm -rf "$work"' EXIT
    assemble "$1" "$2" "$work/os.raw" "''${@:4}"

    confirm_install "''${4-${toString swapGiB}}"
    systemd-repart --definitions=${pkgs.emptyDirectory} --copy-from="$work/os.raw" \
      --dry-run=no --empty=force --offline=yes --seed=random "$disk"
    blockdev --flushbufs "$disk"
  '';
}
