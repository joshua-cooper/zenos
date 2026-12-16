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

# Only public object names may appear in arguments and ukify logs.
declare -A key
efiSource=() ukiSource=() pcrSource=()
if $provider; then
    efiSource=(--private-key-source=provider:pkcs11)
    ukiSource=(--signing-provider=pkcs11)
    pcrSource=(--pcr-certificate="$keys/pcr.crt")
fi

# Check the three identities before creating any output or copying /usr.
for role in db verity pcr; do
    key[$role]=$keys/$role.key
    if $provider; then
        key[$role]=$(<"$keys/$role.uri")
        if ! [[ ${key[$role]} =~ ^pkcs11:[^?[:space:]]+$ ]]; then
            echo "Expected a PKCS#11 URI without a query in $role.uri" >&2
            exit 1
        fi
    fi
    if [[ $role == pcr ]] && ! $provider; then
        openssl pkey -pubin -in "$keys/pcr.pem" -pubout -out "$work/pcr.pem"
    else
        openssl x509 -in "$keys/$role.crt" -noout -pubkey > "$work/$role.pem"
    fi
    # A provider may export an RSA public key in PKCS#1 instead of SPKI.
    openssl pkey -in "${key[$role]}" -pubout | openssl pkey -pubin -pubout > "$work/public.pem"
    if ! cmp -s "$work/public.pem" "$work/$role.pem"; then
        echo "$role signing key does not match its public key." >&2
        exit 1
    fi
done
if cmp -s "$work/db.pem" "$work/verity.pem" || cmp -s "$work/db.pem" "$work/pcr.pem" ||
    cmp -s "$work/verity.pem" "$work/pcr.pem"; then
    echo "Use separate keys for Secure Boot, verity and PCR signing." >&2
    exit 1
fi

mkdir "$work/alternate"
if [[ $alternate ]]; then
    for role in db verity; do
        openssl x509 -in "$alternate/$role.crt" -out "$work/alternate/$role.crt"
    done
    openssl pkey -pubin -in "$alternate/pcr.pem" -pubout -out "$work/alternate/pcr.pem"
    for role in db verity; do
        openssl x509 -in "$work/alternate/$role.crt" -pubkey -noout > "$work/other-$role.pem"
    done
    if (( $(sha256sum "$work"/{db,verity,pcr,other-db,other-verity}.pem "$work/alternate/pcr.pem" |
        cut -d' ' -f1 | sort -u | wc -l) != 6 )); then
        echo "The two signers must use six distinct keys." >&2
        exit 1
    fi
    chmod 755 "$work/alternate"
    chmod 444 "$work/alternate/"*
fi
mkdir -- "$2"
dest=$(realpath -- "$2")
usb=
if (( $# >= 3 )); then usb=$(new_image "$3"); fi
cd "$work"

# Embed one public certificate per role, even for combined PEM inputs.
mkdir -p etc/verity.d
openssl x509 -in "$keys/db.crt" -out db.crt
openssl x509 -in "$keys/verity.crt" -out etc/verity.d/release.crt
sign() {
    openssl cms -sign -binary -noattr -md sha256 -in "$1" \
        -inkey "${key[verity]}" -signer etc/verity.d/release.crt -outform DER -out "$2"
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
    "$tools/systemd-sbsign" sign "${efiSource[@]}" --private-key="${key[db]}" --certificate=db.crt \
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
    -inkey "${key[db]}" -signer db.crt -outform DER -out ipe.p7b
cp "$payload/usrhash" etc/verity.d/usrhash
{ find alternate -print
  printf '%s\n' "${efi[@]}" db.crt ipe.p7b etc/verity.d etc/verity.d/release.crt etc/verity.d/usrhash
} |
    cpio -o -H newc --owner=0:0 > trust.cpio

uki() {
    local prefix=$1 output=$2
    shift 2
    ukify build --config=/dev/null --no-sign-kernel --stub="$payload/stub.efi" --linux="$payload/linux" \
        --initrd="$payload/${prefix}initrd" --initrd=trust.cpio --uname="$(<"$payload/uname")" \
        --cmdline="@$payload/${prefix}cmdline" --os-release="@$payload/os-release" --tools="$tools" \
        --signtool=systemd-sbsign "${ukiSource[@]}" --secureboot-private-key="${key[db]}" --secureboot-certificate=db.crt \
        --output="$output" "$@"
    sbverify --cert db.crt "$output"
}

uki "" "$release.efi" --pcr-banks=sha256 "${pcrSource[@]}" --pcr-private-key="${key[pcr]}" \
    --phases=enter-initrd --sign-initrd-pcrs
artifacts=("$release".usr-*.raw "$release.efi" BOOTX64.EFI pcr.pem)
if [[ $alternate ]]; then
    cat alternate/{db.crt,verity.crt,pcr.pem} | sha256sum > alternate.sha256
    artifacts+=(alternate.sha256)
fi
sha256sum "${artifacts[@]}" > SHA256SUMS
sign SHA256SUMS SHA256SUMS.p7s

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
