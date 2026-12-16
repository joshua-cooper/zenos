finish() {
    if (( $? )); then echo "Operation did not complete." >&2; fi
    read -r -p 'Press Enter to power off. ' _ || true
}
trap finish EXIT

# Only the copy inside the signed UKI is authoritative. The FAT filesystem
# is writable, and the firmware can also accept an EFI file by hash.
check_enrollment() (
    cd "$(mktemp -d)"
    mokutil --is-sb-enabled
    certificates=(db.cer)
    openssl x509 -in /db.crt -outform DER -out db.cer
    if [[ -f /alternate/db.crt ]]; then
        openssl x509 -in /alternate/db.crt -outform DER -out backup.cer
        certificates+=(backup.cer)
    fi
    for cert in "${certificates[@]}"; do
        if ! mcopy -i /dev/disk/by-designator/esp "::$cert" - | cmp -s "$cert" -; then
            echo "USB $cert does not match the signed installer. Check the media."
            exit 1
        fi
    done
    before=$("$firmwareId" "${certificates[@]/#/$PWD/}")
    echo "Firmware db and USB match the signed installer. Compare SHA-256 with the signer."
    sha256sum "${certificates[@]}"
    if [[ -f /install/firmware-id ]]; then
        if [[ $before != "$(< /install/firmware-id)" ]]; then
            echo "PK, KEK, dbx or other db certificates differ from the signed reference."
            echo "Check firmware settings. Disk unchanged."
            exit 1
        fi
        echo "PK, KEK, dbx and all other db certificates match the signed reference."
    fi
)

echo "Install $release"
check_enrollment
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
