#!/usr/bin/env bash
# Sign one update through a disposable software token. The signer sees
# only public certificates and PKCS#11 URIs in its key directory.
set -euo pipefail
export OPENSSL_MODULES="${providerModules:?}"
mkdir token public
export SOFTHSM2_CONF=$PWD/softhsm.conf
echo "directories.tokendir = $PWD/token" > "$SOFTHSM2_CONF"
softhsm2-util --init-token --free --label vm --so-pin 12345678 --pin 123456
openssl req -new -x509 -key keys/pcr.key -subj /CN=PCR -days 2 -out public/pcr.crt
cp keys/{db,verity}.crt public/
id=0
for role in db verity pcr; do
    openssl pkey -in "keys/$role.key" -out import.pem
    softhsm2-util --import import.pem --token vm --pin 123456 --label "$role" --id "0$((++id))"
    rm import.pem
    echo "pkcs11:token=vm;object=$role;type=private" > "public/$role.uri"
done
export OPENSSL_CONF=$PWD/openssl.cnf
cat > "$OPENSSL_CONF" <<'CONF'
openssl_conf = init
[init]
providers = providers
[providers]
default = normal
pkcs11 = token
[normal]
activate = 1
[token]
pkcs11-module-token-pin = 123456
pkcs11-module-quirks = no-deinit
activate = 1
CONF
"${signSecond:?}" --pkcs11 public next
cmp keys/pcr.pem next/pcr.pem

# Exercise the host entry point with certificate and private key labels
# that differ. The reader may return two certificates for the same key.
unset OPENSSL_CONF OPENSSL_MODULES
mkdir running
cp keys/{db.crt,verity.crt,pcr.pem} running/
"$signSecond" --generate-keys running/alternate
add_cert() {
    pkcs11-tool --module "$PKCS11_PROVIDER_MODULE" --login --pin 123456 \
        --write-object "$1" --type cert --id "$2" --label "$3"
}
add_cert public/db.crt 01 boot
add_cert public/verity.crt 02 manifest
if "$hostSign" "$unsigned" rejected </dev/null >rejected.log 2>&1; then exit 1; fi
grep -F 'No matching pcr certificate' rejected.log
test ! -e rejected
add_cert public/pcr.crt 03 policy
openssl req -new -x509 -key keys/pcr.key -subj /CN=Other -days 2 -out other.crt
add_cert other.crt 03 other

# The real entry point reads from /dev/tty. Only use the dummy SoftHSM PIN.
printf '123456\n' | SHELL="$BASH" script -qec '"$hostSign" "$unsigned" signed' /dev/null
cat running/alternate/{db.crt,verity.crt,pcr.pem} | sha256sum | cmp - signed/alternate.sha256
cmp keys/pcr.pem signed/pcr.pem
(cd signed && sha256sum -c SHA256SUMS)
