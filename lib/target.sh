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

# Address the new partitions by disk and number. An installer can have
# exactly the same partition UUIDs as the disk we just wrote.
verify_install() {
    local esp=$1 signature=$2 offset data tree sig hash file
    echo "Verifying the installed image..."
    blockdev --flushbufs "$disk"
    # Give mtools the exact ESP offset instead of probing disk geometry.
    read -r offset data tree sig < <(sfdisk --json "$disk" | jq -er '
      .partitiontable | [(.sectorsize * .partitions[0].start), .partitions[1:4][].node] | @tsv
    ')
    cmp "$signature" "$sig"
    # Read the first JSON value, ignoring zero padding in the 16 KiB slot.
    hash=$(jq -ner 'input.rootHash' "$signature")
    veritysetup verify "$data" "$tree" "$hash"
    for file in "$esp"/EFI/*/* "$esp"/loader/*; do
        mcopy -i "$disk@@$offset" "::${file#"$esp"/}" - | cmp - "$file"
    done
    echo "Installed $release on $disk."
}
