source=${1:?usage: image-update DIRECTORY-OR-HTTPS-URL}
exec 9>/run/image/update.lock
flock -n 9 || { echo "Another update is in progress" >&2; exit 1; }
work=$(mktemp -d /var/tmp/update.XXXXXX)
trap 'rm -rf "$work"' EXIT

stage-release /run/image/verity.crt "$source" "$work/release"
uki=("$work/release/$id"_*.efi)
if (( ${#uki[@]} != 1 )) || ! [[ ${uki[0]##*/} =~ ^${id}_([0-9]+(\.[0-9]+)*)\.efi$ ]]; then
    echo "Expected a single release for $id" >&2
    exit 1
fi
version=${BASH_REMATCH[1]}
if ! systemd-analyze compare-versions "$version" gt "$current"; then
    echo "Refusing to update $current to $version" >&2
    exit 1
fi

# Keep the current release authorized until the new one passes boot checks.
cmp /run/image/pcr.pem "$work/release/pcr.pem"
sbverify --cert /run/image/db.crt "${uki[0]}"
sbverify --cert /run/image/db.crt "$work/release/BOOTX64.EFI"
"$sysupdate" --transfer-source="$work/release" list "$version"
image-policy "${uki[0]}"
"$sysupdate" --transfer-source="$work/release" update "$version"
