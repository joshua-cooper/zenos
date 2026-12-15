#!/usr/bin/env bash
set -euo pipefail
umask 077
mkdir keys
cd keys
ukify genkey --config=/dev/null --secureboot-certificate-validity=2 \
    --secureboot-certificate-common-name="VM only" \
    --secureboot-private-key=db.key --secureboot-certificate=db.crt \
    --pcr-private-key=pcr.key --pcr-public-key=pcr.pem
openssl req -quiet -newkey rsa:3072 -noenc -x509 -sha256 -days 2 \
    -subj "/CN=VM only release" -addext "basicConstraints=critical,CA:FALSE" \
    -addext "keyUsage=critical,digitalSignature" -keyout verity.key -out verity.crt
