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

confirm_change() {
    local action=$1 confirmation
    printf 'Type %s %s to continue\n' "$action" "$disk"
    IFS= read -r confirmation
    if [[ $confirmation != "$action $disk" ]]; then
        echo "Confirmation did not match. Disk unchanged." >&2
        exit 1
    fi

    # Recheck after the prompt. A busy kernel partition refuses BLKRRPART.
    check_disk
    blockdev --rereadpt "$disk"
}

confirm_install() {
    local swap=$1 minimum
    if ! [[ $swap =~ ^[1-9][0-9]{0,4}$ ]]; then
        echo "Expected a swap size in GiB from 1 to 99999" >&2
        exit 1
    fi
    minimum=$(((minimumMiB + swap * 1024) * 1024**2))
    if (( $(blockdev --getsize64 "$disk") < minimum )); then
        echo "Disk too small. Need at least $minimum bytes" >&2
        exit 1
    fi
    lsblk -o NAME,SIZE,MODEL,SERIAL,FSTYPE,MOUNTPOINTS "$disk"
    printf 'All data on %s will be lost. Swap will be %s GiB.\n' "$disk" "$swap"
    confirm_change ERASE
}
