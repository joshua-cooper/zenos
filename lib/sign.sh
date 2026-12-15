umask 077
if (( $# < 2 || $# > 3 )); then
    echo "Usage: sign-release KEYS RELEASE [USB-IMAGE]" >&2
    exit 1
fi
keys=$(realpath -e -- "$1")
mkdir -- "$2"
dest=$(realpath -- "$2")
usb=
if (( $# == 3 )); then usb=$(new_image "$3"); fi
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"

# Embed one public certificate per role, even for combined PEM inputs.
mkdir -p etc/verity.d
openssl x509 -in "$keys/db.crt" -out db.crt
openssl x509 -in "$keys/verity.crt" -out etc/verity.d/release.crt
sign() {
    openssl cms -sign -binary -noattr -md sha256 -in "$1" \
        -inkey "$keys/verity.key" -signer etc/verity.d/release.crt -outform DER -out "$2"
}

hash=$(<"$payload/usrhash")
sign "$payload/usrhash" hash.p7s
cp "$payload/payload.raw" "$release.raw"
chmod u+w "$release.raw"
systemd-repart --offline=yes --dry-run=no --definitions="$payload/repart.d" \
    --seed="${hash:0:32}" --join-signature="$hash:$work/hash.p7s" --certificate=etc/verity.d/release.crt \
    --split=yes --json=short "$release.raw" > /dev/null
veritysetup verify "$release".usr-x86-64.*.raw "$release".usr-x86-64-verity.*.raw "$hash"
# Repart trims trailing zeros on split. Fill the entire signature slot.
sig=("$release".usr-x86-64-verity-sig.*.raw)
test "$(stat -c %s "${sig[0]}")" -le 16384
truncate -s 16384 "${sig[0]}"

sign_efi() {
    "$tools/systemd-sbsign" sign --private-key="$keys/db.key" --certificate=db.crt \
        --output="$2" "$1"
    sbverify --cert db.crt "$2"
}
sign_efi "$payload/boot.efi" BOOTX64.EFI
efi=(BOOTX64.EFI)
if [[ -f $payload/fwupdx64.efi ]]; then
    sign_efi "$payload/fwupdx64.efi" fwupdx64.efi.signed
    efi+=(fwupdx64.efi.signed)
fi
openssl cms -sign -binary -noattr -nodetach -md sha256 -in "$payload/ipe" \
    -inkey "$keys/db.key" -signer db.crt -outform DER -out ipe.p7b
cp "$payload/usrhash" etc/verity.d/usrhash
printf '%s\n' "${efi[@]}" db.crt ipe.p7b etc/verity.d etc/verity.d/release.crt etc/verity.d/usrhash |
    cpio -o -H newc --owner=0:0 > trust.cpio

uki() {
    local prefix=$1 output=$2
    shift 2
    ukify build --config=/dev/null --no-sign-kernel --stub="$payload/stub.efi" --linux="$payload/linux" \
        --initrd="$payload/${prefix}initrd" --initrd=trust.cpio --uname="$(<"$payload/uname")" \
        --cmdline="@$payload/${prefix}cmdline" --os-release="@$payload/os-release" --tools="$tools" \
        --signtool=systemd-sbsign --secureboot-private-key="$keys/db.key" --secureboot-certificate=db.crt \
        --output="$output" "$@"
    sbverify --cert db.crt "$output"
}

uki "" "$release.efi" --pcr-banks=sha256 --pcr-private-key="$keys/pcr.key" \
    --phases=enter-initrd --sign-initrd-pcrs
openssl pkey -in "$keys/pcr.key" -pubout -out pcr.pem
artifacts=("$release".usr-*.raw "$release.efi" BOOTX64.EFI pcr.pem)
sha256sum "${artifacts[@]}" > SHA256SUMS
sign SHA256SUMS SHA256SUMS.p7s

if [[ -n ${usb:-} ]]; then
    # The installer UKI authenticates the exact EFI files put on the target.
    mkdir -p install/EFI/{BOOT,Linux,systemd} esp/EFI/BOOT
    cp BOOTX64.EFI install/EFI/BOOT/
    cp BOOTX64.EFI install/EFI/systemd/systemd-bootx64.efi
    cp "$release.efi" install/EFI/Linux/
    find install -print | cpio -o -H newc --owner=0:0 > install.cpio
    uki installer- esp/EFI/BOOT/BOOTX64.EFI --initrd=install.cpio
    openssl x509 -in db.crt -outform DER -out esp/db.cer
    write_image . "$usb"
    echo "Check the USB db.cer fingerprint before enrolling it in firmware."
    openssl x509 -in db.crt -noout -sha256 -fingerprint
fi
mv "${artifacts[@]}" SHA256SUMS SHA256SUMS.p7s "$dest/"
