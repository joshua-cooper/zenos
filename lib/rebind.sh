# A replacement board changes the UUID required for /var by DPS.
# Only the GPT entry needs to change. Leave LUKS and recovery to the OS.
rebind_var() {
    local expected partition
    if [[ $(systemd-id128 -u machine-id) != "$(tr A-F a-f </sys/class/dmi/id/product_uuid)" ]]; then
        echo "Cannot establish the firmware identity." >&2
        exit 1
    fi
    expected=$(systemd-id128 -u var-partition-uuid)
    lsblk -o NAME,SIZE,MODEL,SERIAL,PARTLABEL,FSTYPE "$disk"
    partition=$(lsblk -Jlo PARTN,PARTTYPE,PARTLABEL,FSTYPE "$disk" |
        jq -er --arg type "$(systemd-id128 show -uP var)" --arg label "${release%_*}-var" '
          [.blockdevices[] | select(.parttype == $type)] | select(length == 1) |
          .[0] | select(.partlabel == $label and .fstype == "crypto_LUKS") | .partn
        ') || {
        echo "Expected one encrypted ${release%_*}-var partition." >&2
        exit 1
    }
    if [[ $(sfdisk --part-uuid "$disk" "$partition") == "${expected^^}" ]]; then
        echo "The partition already belongs to this machine."
        return
    fi
    echo "Change the GPT UUID of partition $partition to $expected."
    echo "You will need the disk recovery method at the next boot."
    confirm_change REBIND
    sfdisk --lock=yes --part-uuid "$disk" "$partition" "$expected"
    blockdev --flushbufs "$disk"
    test "$(sfdisk --part-uuid "$disk" "$partition")" = "${expected^^}"
    echo "Reconnected /var. Boot from the installed disk and run image-reseal."
}
