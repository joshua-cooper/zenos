#!/usr/bin/env bash
# Run before enrollment, or pass the exact DER certificates added since then.
set -euo pipefail
export LC_ALL=C
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
(cd "$work" && mokutil --db --export)
shopt -s nullglob

# Keep duplicates. Only the exact new certificates may be absent from the
# reference. Firmware can reorder the signature lists during enrollment.
exclude() {
    local cert
    for cert in "$work"/DB-*.der; do
        if cmp -s "$1" "$cert"; then
            rm "$cert"
            return
        fi
    done
    echo "Installer certificate missing from firmware db. Check Secure Boot settings." >&2
    exit 1
}
for added in "$@"; do exclude "$added"; done

{
    for var in /sys/firmware/efi/efivars/{PK,KEK,dbx}-*; do sha256sum "$var"; done
    for cert in "$work"/DB-*.der; do sha256sum "$cert"; done | cut -d' ' -f1 | sort
} | sha256sum | cut -d' ' -f1
