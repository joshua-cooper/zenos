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
# Multiple OpenSSL and systemd processes need the same PIN. Only the
# temporary filename enters their configuration. Never log the PIN.
test "$(stat -f -c %T /dev/shm)" = tmpfs
dir=$(mktemp -d /dev/shm/zenos.XXXXXXXX)
trap 'rm -rf "$dir"' EXIT
export OPENSSL_MODULES="$providerModules" OPENSSL_CONF=$dir/openssl.cnf
cat > "$OPENSSL_CONF" <<CONF
openssl_conf = init
[init]
providers = providers
[providers]
default = normal
pkcs11 = token
[normal]
activate = 1
[token]
pkcs11-module-token-pin = file:$dir/pin
activate = 1
CONF
IFS= read -rs -p 'YubiKey PIV PIN: ' pin </dev/tty
echo
printf '%s' "$pin" > "$dir/pin"
unset pin
echo "Touch the signing YubiKey each time it flashes. There may be a pause between signatures."
sign-release --pkcs11 "$@"
