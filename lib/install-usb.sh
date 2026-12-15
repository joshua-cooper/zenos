finish() {
    if (( $? )); then echo "Operation did not complete." >&2; fi
    read -r -p 'Press Enter to power off. ' _ || true
}
trap finish EXIT

echo "Install $release"
echo "Checking the installation media..."
hash=$(< /etc/verity.d/usrhash)
veritysetup verify /dev/disk/by-designator/usr-verity-data /dev/disk/by-designator/usr-verity "$hash"

lsblk -d -o PATH,SIZE,MODEL,SERIAL,TRAN,RO
echo "For a motherboard replacement, enter REBIND instead of a destination."
printf 'Destination disk (full path, empty to cancel): '
IFS= read -r target
if [[ $target == REBIND ]]; then
    read -r -p 'Installed disk (full path): ' target
    select_disk "$target"
    rebind_var
    exit 0
fi
[[ -n $target ]] || exit 0
select_disk "$target"
printf 'Swap in GiB [%s]: ' "$defaultSwap"
IFS= read -r swap
confirm_install "${swap:-$defaultSwap}"

mkdir -p /run/esp/loader
printf 'editor no\n' > /run/esp/loader/loader.conf
if [[ $swap ]]; then printf '%s\n' "$swap" > /run/esp/loader/swap-gib; fi
cp -r /install/EFI /run/esp/
systemd-repart --copy-source=/run --definitions=/etc/install.d \
    --dry-run=no --empty=force --offline=no --seed=random "$disk"
blockdev --flushbufs "$disk"
echo "Verifying the installed image..."
table=$(sfdisk --json "$disk")
data=$(jq -er '.partitiontable.partitions[1].node' <<< "$table")
tree=$(jq -er '.partitiontable.partitions[2].node' <<< "$table")
veritysetup verify "$data" "$tree" "$hash"
echo "Installed $release on $disk. Remove the USB drive after shutdown."
