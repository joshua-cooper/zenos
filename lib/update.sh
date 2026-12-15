check=false
if [[ ${1:-} == --check ]]; then check=true; shift; fi
if (( $# != 1 )) || [[ -z $1 ]]; then
    echo "Usage: image-update [--check] DIRECTORY-OR-HTTPS-URL" >&2
    exit 1
fi
work=$(mktemp -d /var/tmp/update.XXXXXX)
trap 'rm -rf "$work"' EXIT

read_manifest /run/image/verity.crt "$1" "$work/release"
uki=()
for file in "${artifacts[@]}"; do
    if [[ $file == "$id"_*.efi ]]; then uki+=("$file"); fi
done
if (( ${#uki[@]} != 1 )) || ! [[ ${uki[0]} =~ ^${id}_([0-9]+(\.[0-9]+)*)\.efi$ ]]; then
    echo "Expected a single release for $id" >&2
    exit 1
fi
version=${BASH_REMATCH[1]}
if $check; then
    echo "Running $id $current. Signed release $version."
    exit 0
fi
if ! systemd-analyze compare-versions "$version" gt "$current"; then
    echo "Refusing to update $current to $version" >&2
    exit 1
fi

if (( EUID )); then
    echo "Run image-update as root to install a release." >&2
    exit 1
fi
exec 9>/run/image/update.lock
flock -n 9 || { echo "Another update is in progress" >&2; exit 1; }
if test -d "/var/lib/image-pending/$current"; then
    echo "Finish image-commit.service before installing another release" >&2
    exit 1
fi
# Keep the current release authorized until the new one passes boot checks.
stage_files
cmp /run/image/pcr.pem "$staging/pcr.pem"
sbverify --cert /run/image/db.crt "$staging/${uki[0]}"
sbverify --cert /run/image/db.crt "$staging/BOOTX64.EFI"
transfer=("$sysupdate" --transfer-source="$staging")
"${transfer[@]}" list "$version"
image-policy "$staging/${uki[0]}"
# Always replace the inactive slot from the verified files, including
# partially acquired or exhausted entries. ProtectVersion pins this boot.
"${transfer[@]}" --instances-max=1 vacuum
"${transfer[@]}" update "$version"
