umask 077
if [[ ${1:-} == --generate-keys ]]; then
    if (( $# != 2 )); then
        echo "Usage: sign-release --generate-keys NEW-DIRECTORY" >&2
        exit 1
    fi
    exec "$generateKeys" "$2" "${release%_*}" 3650
fi
provider=false
if [[ ${1:-} == --pkcs11 ]]; then provider=true; shift; fi
alternate=
if [[ ${1:-} == --alternate ]]; then
    alternate=$(realpath -e -- "${2:?Expected the alternate public directory}")
    shift 2
fi
if (( $# < 2 || $# > 4 )); then
    echo "Usage: sign-release [--pkcs11] [--alternate PUBLIC] KEYS RELEASE [USB-IMAGE [FIRMWARE-ID]]" >&2
    exit 1
fi
if (( $# == 4 )) && ! [[ $4 =~ ^[a-f0-9]{64}$ ]]; then
    echo "Expected the SHA-256 from firmware-id.sh." >&2
    exit 1
fi
keys=$(realpath -e -- "$1")
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

[[ ! -e $2 && ! -L $2 ]] || { echo "Output already exists" >&2; exit 1; }
dest=$(realpath -m -- "$2")
usb=
if (( $# >= 3 )); then usb=$(new_image "$3"); fi
sign_update
mkdir -- "$dest"
if [[ -n ${usb:-} ]]; then
    # Bind the target EFI files and the exact signature slot to the installer UKI.
    copy_efi . install
    cp "${sig[0]}" install/verity-sig.raw
    if (( $# == 4 )); then printf '%s\n' "$4" > install/firmware-id; fi
    find install -print | cpio -o -H newc --owner=0:0 > install.cpio
    mkdir -p esp/EFI/BOOT
    uki installer- esp/EFI/BOOT/BOOTX64.EFI --initrd=install.cpio
    openssl x509 -in db.crt -outform DER -out esp/db.cer
    if [[ $alternate ]]; then openssl x509 -in alternate/db.crt -outform DER -out esp/backup.cer; fi
    cp "$enrollment" esp/README.TXT
    write_image . --empty=create --size=auto "$usb"
    echo "Keep this SHA-256 separately. Verify db.cer before appending it to firmware db."
    (cd esp && sha256sum ./*.cer)
fi
mv "${artifacts[@]}" SHA256SUMS SHA256SUMS.p7s "$dest/"
