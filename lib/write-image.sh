# Both the installed image and the compact USB take their partition
# UUIDs from the filenames covered by the signed manifest.
mkdir definitions
cp -L "$layout"/*.conf definitions/
chmod u+w definitions/*.conf
partition() {
    local index=$1 type=$2 files uuid
    files=("$parts/$name.$type."*.raw)
    test "${#files[@]}" = 1 && test -f "${files[0]}" || exit 1
    uuid=${files[0]%.raw}
    uuid=${uuid##*.}
    [[ $uuid =~ ^[a-f0-9]{32}$ ]]
    ln "${files[0]}" "$type.raw"
    printf 'UUID=%s\n' "$uuid" >> "definitions/$index-$type.conf"
}
partition 20 usr-x86-64
partition 21 usr-x86-64-verity
partition 22 usr-x86-64-verity-sig

TMPDIR="$PWD" systemd-repart --definitions="$PWD/definitions" --root="$PWD" --size=auto \
    --offline=yes --dry-run=no --empty=create --seed=random "$image"
