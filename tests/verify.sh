#!/usr/bin/env bash
set -euo pipefail

# Exercise the offline command separately from the short-lived VM keys.
"${signFirst:?}" --generate-keys fresh
test "$(stat -c %a fresh)" = 700
for key in fresh/*.key; do test "$(stat -c %a "$key")" = 600; done
if "$signFirst" --generate-keys fresh >rejected.log 2>&1; then exit 1; fi
openssl x509 -in fresh/db.crt -outform DER | cmp - fresh/db.cer
rm -r fresh

if "$signFirst" keys rejected bad.raw invalid >rejected.log 2>&1; then exit 1; fi
test ! -e rejected
test ! -e bad.raw
grep -F 'Expected the SHA-256' rejected.log

# Supplying a matching pair for the wrong role must also fail.
reject_keys() {
    if "${signFirst:?}" wrong rejected >rejected.log 2>&1; then exit 1; fi
    test ! -e rejected
    grep -F "$1" rejected.log
}

cp -r keys wrong
cp keys/db.key wrong/pcr.key
reject_keys 'pcr signing key does not match'
openssl x509 -in keys/db.crt -pubkey -noout > wrong/pcr.pem
reject_keys 'Use separate keys'
cp keys/verity.crt wrong/db.crt
reject_keys 'db signing key does not match'
rm -r wrong

# Each failure must happen before assembly creates the destination.
reject() {
    if assemble "$1" damaged rejected.raw >rejected.log 2>&1; then exit 1; fi
    test ! -e rejected.raw
    grep -F "$2" rejected.log
}

mkdir damaged
cp -R --reflink=auto next/. damaged/
reject keys/db.crt 'CMS Verification failure'
echo >> damaged/SHA256SUMS
reject keys/verity.crt 'CMS Verification failure'
truncate -s 65537 damaged/SHA256SUMS
reject keys/verity.crt 'Invalid or oversized release file'
rm damaged/SHA256SUMS
ln -s ../next/SHA256SUMS damaged/
reject keys/verity.crt 'Invalid or oversized release file'
rm damaged/SHA256SUMS
mkfifo damaged/SHA256SUMS
reject keys/verity.crt 'Invalid or oversized release file'
rm damaged/SHA256SUMS
cp next/SHA256SUMS damaged/
truncate -s 0 damaged/*.usr-x86-64-verity-sig.*.raw
reject keys/verity.crt 'FAILED'
rm -r damaged
