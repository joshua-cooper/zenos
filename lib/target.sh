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

select_disk() {
    disk=$(realpath -e -- "$1")
    test -b "$disk"
    sequence=$(blockdev --getdiskseq "$disk")
    check_disk
}

confirm_install() {
    local bytes=$1 swap=$2 minimum confirmation
    if ! [[ $swap =~ ^[1-9][0-9]{0,4}$ ]]; then
        echo "Expected a swap size in GiB from 1 to 99999" >&2
        exit 1
    fi
    # Reserve the signed initrd's swap, root and home minima.
    minimum=$((bytes + (swap + 2) * 1024**3))
    if (( $(blockdev --getsize64 "$disk") < minimum )); then
        echo "Disk too small. Need at least $minimum bytes" >&2
        exit 1
    fi
    lsblk -o NAME,SIZE,MODEL,SERIAL,FSTYPE,MOUNTPOINTS "$disk"
    printf 'All data on %s will be lost. Swap will be %s GiB.\n' "$disk" "$swap"
    printf 'Type ERASE %s to continue\n' "$disk"
    IFS= read -r confirmation
    if [[ $confirmation != "ERASE $disk" ]]; then
        echo "Confirmation did not match. Disk unchanged." >&2
        exit 1
    fi

    # Recheck after the prompt. A busy kernel partition refuses BLKRRPART.
    check_disk
    blockdev --rereadpt "$disk"
}
