umask 077
ulimit -c 0
if [[ ${1:-} == --export ]]; then
    if (( $# != 3 )) || ! [[ $2 =~ ^[0-9]+$ ]]; then
        echo "Usage: sign-yubikey --export SERIAL NEW-DIRECTORY" >&2
        exit 1
    fi
    mkdir -- "$3"
    cd "$3"
    # YKCS11 maps PIV slots 82, 83 and 84 to binary IDs 5, 6 and 7.
    for entry in db:82:05 verity:83:06 pcr:84:07; do
        IFS=: read -r role slot id <<< "$entry"
        ykman --device "$2" piv certificates export "$slot" "$role.crt"
        openssl x509 -in "$role.crt" -pubkey -noout > "$role.pem"
        printf 'pkcs11:serial=%s;id=%%%s;type=private\n' "$2" "$id" > "$role.uri"
    done
    openssl x509 -in db.crt -outform DER -out db.cer
    sha256sum db.cer verity.crt pcr.pem
    exit 0
fi

if (( $# < 2 )); then
    echo "Usage: sign-yubikey [--alternate PUBLIC] PUBLIC RELEASE [USB-IMAGE [FIRMWARE-ID]]" >&2
    exit 1
fi
dir=$(mktemp -d /dev/shm/zenos.XXXXXXXX)
trap 'rm -rf "$dir"' EXIT
