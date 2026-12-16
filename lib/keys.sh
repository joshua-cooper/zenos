set -euo pipefail
umask 077
mkdir -m 700 -- "$1"
cd "$(realpath -e -- "$1")"
name=$2 days=$3

ukify genkey --config=/dev/null --secureboot-certificate-validity="$days" \
    --secureboot-certificate-common-name="$name Secure Boot" \
    --secureboot-private-key=db.key --secureboot-certificate=db.crt \
    --pcr-private-key=pcr.key --pcr-public-key=pcr.pem
openssl req -quiet -newkey rsa:3072 -noenc -x509 -sha256 -days "$days" \
    -subj "/CN=$name release" -addext "basicConstraints=critical,CA:FALSE" \
    -addext "keyUsage=critical,digitalSignature" -keyout verity.key -out verity.crt
openssl x509 -in db.crt -outform DER -out db.cer
echo "Record these public file hashes separately and back up the entire key directory."
sha256sum db.cer pcr.pem verity.crt
