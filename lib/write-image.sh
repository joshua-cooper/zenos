new_image() {
    if [[ -e $1 || -L $1 ]]; then
        echo "Expected a new image path: $1" >&2
        exit 1
    fi
    realpath -m -- "$1"
}

# The signed filenames carry the partition UUIDs. All other partition
# settings come from the selected disk layout.
write_image() {
    local parts=$1 image=$2 index=20 type files uuid
    mkdir definitions
    cp -L "$layout"/*.conf definitions/
    chmod u+w definitions/*.conf
    for type in usr-x86-64{,-verity,-verity-sig}; do
        files=("$parts/$release.$type."*.raw)
        test "${#files[@]}" = 1 && test -f "${files[0]}" || exit 1
        uuid=${files[0]%.raw}
        uuid=${uuid##*.}
        [[ $uuid =~ ^[a-f0-9]{32}$ ]]
        ln "${files[0]}" "$type.raw"
        printf 'UUID=%s\n' "$uuid" >> "definitions/$index-$type.conf"
        ((index+=1))
    done

    TMPDIR="$PWD" systemd-repart --definitions="$PWD/definitions" --root="$PWD" --size=auto \
        --offline=yes --dry-run=no --empty=create --seed=random "$image"
}
