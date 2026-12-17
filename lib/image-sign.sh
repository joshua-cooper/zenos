umask 077
ulimit -c 0
die() { echo "$*" >&2; exit 1; }
(( $# == 2 )) || die "Usage: image-sign PAYLOAD NEW-RELEASE"
[[ ! -e $2 && ! -L $2 ]] || die "Output already exists"
dest=$(realpath -m -- "$2")
work=$(mktemp -d /var/tmp/image-sign.XXXXXXXX)
dir=
trap 'rm -rf -- "$work" "$dir"' EXIT
payload=$work/payload
keys=$work/keys
trust=$(realpath -e -- "$trust")
alternate=$trust/alternate
provider=true
mkdir "$payload" "$keys"
unset OPENSSL_CONF OPENSSL_MODULES GNUTLS_PIN GNUTLS_SO_PIN

# Snapshot only regular files from a materialized payload. Never source the
# candidate os-release or give candidate repart definitions to the host.
(
    unset CDPATH
    cd -P -- "$1"
    for file in os-release usrhash uname cmdline linux initrd stub.efi boot.efi fwupdx64.efi payload.raw; do
        if [[ $file == fwupdx64.efi && ! -e $file && ! -L $file ]]; then continue; fi
        [[ -f $file && ! -L $file ]] || die "Expected regular file: $file"
        case $file in
            payload.raw) limit=16384 ;;
            *.efi|linux|initrd) limit=512 ;;
            *) limit=1 ;;
        esac
        size=$(stat -c %s "$file")
        (( size > 0 && size <= limit * 1024 * 1024 )) || die "Invalid size: $file"
        dd if="$file" of="$payload/$file" bs=1M count="${size}B" iflag=fullblock,nofollow,nonblock status=none
        [[ $(stat -c %s "$payload/$file") == "$size" ]] || die "Short read: $file"
    done
)
cd "$work"
[[ $(sed -n 's/^IMAGE_ID=//p' payload/os-release) == "$id" ]] || die "Wrong image ID"
candidate=$(sed -n 's/^IMAGE_VERSION=//p' payload/os-release)
[[ $candidate =~ ^[0-9]+(\.[0-9]+)*$ ]] || die "Invalid image version"
release=${id}_$candidate
(( ${#release} <= 25 )) || die "Image label too long"
systemd-analyze compare-versions "$candidate" gt "$version" || die "Expected a newer release"
hash=$(<payload/usrhash)
[[ $hash =~ ^[0-9a-f]{64}$ && $(stat -c %s payload/usrhash) == 64 ]] || die "Invalid root hash"
cmdline=$(<payload/cmdline)
[[ $cmdline == *"systemd.image_filter=usr=$release:usr-verity=${release}_verity:usr-verity-sig=${release}_verity_sig:"* &&
   $cmdline == *" rd.usrhash=$hash" ]] || die "Boot parameters do not match payload"
[[ $(<payload/uname) =~ ^[a-zA-Z0-9._+-]+$ ]] || die "Invalid kernel version"
mkdir payload/repart.d
for conf in "$templates"/*.conf; do
    sed "s/@release@/$release/g" "$conf" > "payload/repart.d/${conf##*/}"
done
sed "s/@hash@/$hash/g" "$policy" > payload/ipe

# Match public certificates before asking for a PIN. Private objects need
# only share the certificate's CKA_ID, not its label or a vendor slot number.
p11() { p11tool --provider="$PKCS11_PROVIDER_MODULE" "$@"; }
urls=$(p11 --list-all-certs --only-urls pkcs11:) || die "Cannot enumerate token certificates"
serial=
while IFS= read -r uri; do
    [[ $uri =~ \;serial=([a-zA-Z0-9._-]+)\; ]] || die "Missing token serial"
    token=${BASH_REMATCH[1]}
    [[ $uri =~ \;id=((%[0-9a-fA-F]{2})+)\; ]] || continue
    object=${BASH_REMATCH[1]}
    selector="pkcs11:serial=$token;id=$object"
    # A token may also expose an attestation certificate with the same ID.
    [[ $uri == pkcs11:* && $uri != *"?"* ]] || die "Invalid certificate URI"
    p11 --export "$uri" | openssl x509 > cert
    openssl x509 -in cert -pubkey -noout > pub
    if cmp -s cert "$trust/db.crt"; then role=db
    elif cmp -s cert "$trust/verity.crt"; then role=verity
    elif cmp -s pub "$trust/pcr.pem"; then role=pcr
    else continue
    fi
    [[ -z $serial || $serial == "$token" ]] || die "Ambiguous signing identity"
    if [[ -e $keys/$role.uri ]]; then
        [[ $(<"$keys/$role.uri") == "$selector;type=private" ]] || die "Ambiguous $role key"
        continue
    fi
    serial=$token
    cp cert "$keys/$role.crt"
    echo "$selector;type=private" > "$keys/$role.uri"
done <<< "$urls"
for role in db verity pcr; do
    [[ -s $keys/$role.uri ]] || die "No matching $role certificate for the running signer"
done
for file in db.crt verity.crt pcr.pem; do
    [[ -s $alternate/$file ]] || die "Missing alternate $file"
done
echo "Signing $id $version -> $candidate with the running identity and preserving the alternate"
echo "Verity root: $hash"
dir=$(mktemp -d /dev/shm/zenos.XXXXXXXX)
token_pin
sign_update
openssl cms -verify -binary -inform DER -in SHA256SUMS.p7s -content SHA256SUMS \
    -nointern -noverify -certfile "$trust/verity.crt" -out /dev/null
sha256sum --strict --check SHA256SUMS
cmp pcr.pem "$trust/pcr.pem"
cat "$alternate"/{db.crt,verity.crt,pcr.pem} | sha256sum | cmp - alternate.sha256
mkdir -- "$dest"
mv "${artifacts[@]}" SHA256SUMS SHA256SUMS.p7s "$dest/"
echo "Verified release: $dest"
