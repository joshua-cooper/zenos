source=${1:?usage: image-update DIRECTORY-OR-HTTPS-URL}
exec 9>/run/image/update.lock
flock -n 9 || { echo "Another update is in progress" >&2; exit 1; }
if test -d "/var/lib/image-pending/$current"; then
    echo "Finish image-commit.service before installing another release" >&2
    exit 1
fi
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
transfer=("$sysupdate" --transfer-source="$work/release")
"${transfer[@]}" list "$version"
# An exhausted release is still "installed" to sysupdate. Drop it before
# retrying, with the running version protected by every transfer.
exhausted=("/boot/EFI/Linux/${id}_${version}"+0*.efi)
if test -f "${exhausted[0]}"; then
    "${transfer[@]}" --instances-max=1 vacuum
fi
image-policy "${uki[0]}"
"${transfer[@]}" update "$version"
