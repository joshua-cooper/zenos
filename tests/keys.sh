#!/usr/bin/env bash
set -euo pipefail
umask 077
mkdir keys
for key in db pcr verity; do
    openssl req -quiet -newkey rsa:3072 -noenc -x509 -sha256 -days 2 \
        -subj "/CN=VM only $key" -keyout "keys/$key.key" -out "keys/$key.crt"
done
