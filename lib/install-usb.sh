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
echo "Enter CHECK to test boot support without selecting a disk."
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
echo "Checking TPM measurements..."
mcopy -i /dev/disk/by-designator/esp ::EFI/BOOT/BOOTX64.EFI /run/installer.efi
if ! SYSTEMD_LOG_LEVEL=warning "$imagePcrlock" --check /run/installer.efi >/dev/null; then
    echo "Cannot validate TPM measurements. Disk unchanged." >&2
    exit 1
fi
rm /run/installer.efi
if [[ $target == CHECK ]]; then
    echo "Installer, Secure Boot and TPM checks passed. No disk selected."
    exit 0
fi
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
verify_install /run/esp /install/verity-sig.raw
echo "Remove the USB drive after shutdown."
