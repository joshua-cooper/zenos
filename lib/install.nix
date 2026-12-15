{
  pkgs,
  assemble,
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
  text = ''
    if (( EUID || $# < 3 || $# > 4 )); then
      echo "Run as root: install-image CERT RELEASE WHOLE-DISK [SWAP-GIB]" >&2
      exit 1
    fi
    disk=$(realpath -e -- "$3")
    test -b "$disk"
    sequence=$(blockdev --getdiskseq "$disk")
    check_disk() {
      test "$(blockdev --getdiskseq "$disk")" = "$sequence"
      lsblk -J -o NAME,TYPE,RO,LOG-SEC,MOUNTPOINTS "$disk" | jq -e '
        .blockdevices | length == 1 and .[0].type == "disk" and .[0]."log-sec" == 512
        and all(.[] | recurse(.children[]?);
          (.type == "disk" or .type == "part") and (.ro | not) and all(.mountpoints[]; . == null))
      ' >/dev/null || {
        echo "Expected an unused, writable whole disk with 512-byte sectors" >&2
        exit 1
      }
    }
    check_disk
    work=$(mktemp -d)
    trap 'rm -rf "$work"' EXIT
    assemble "$1" "$2" "$work/os.raw" "''${@:4}"

    # Leave room for the signed initrd's swap, root and home minima.
    swap=''${4-${toString swapGiB}}
    minimum=$(( $(stat -c %s "$work/os.raw") + (swap + 2) * 1024**3 ))
    if (( $(blockdev --getsize64 "$disk") < minimum )); then
      echo "Disk too small. Need at least $minimum bytes" >&2
      exit 1
    fi
    lsblk -o NAME,SIZE,MODEL,SERIAL,FSTYPE,MOUNTPOINTS "$disk"
    printf 'All data on %s will be lost. Type ERASE %s to continue\n' "$disk" "$disk"
    read -r confirmation
    [[ $confirmation == "ERASE $disk" ]] || exit 1

    # Recheck after the prompt. A busy kernel partition refuses BLKRRPART.
    check_disk
    blockdev --rereadpt "$disk"
    systemd-repart --definitions=${pkgs.emptyDirectory} --copy-from="$work/os.raw" \
      --dry-run=no --empty=force --offline=yes --seed=random "$disk"
    blockdev --flushbufs "$disk"
  '';
}
