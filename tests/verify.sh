#!/usr/bin/env bash
set -euo pipefail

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
