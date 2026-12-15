release=$(realpath "${1:?usage: assemble RELEASE NEW-IMAGE}")
image=$(realpath -m "${2:?missing image path}")
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"

mkdir -p esp/EFI/{BOOT,Linux} definitions
cp "$release/BOOTX64.EFI" esp/EFI/BOOT/
cp "$release/$name.efi" esp/EFI/Linux/
cat > definitions/10-esp.conf <<EOF_ESP
[Partition]
Type=esp
Format=vfat
CopyFiles=/esp:/
SizeMinBytes=1G
SizeMaxBytes=1G
EOF_ESP

slot() {
    local order=$1 type=$2 size=$3 files uuid
    files=("$release/$name.$type."*.raw)
    test "${#files[@]}" = 1 && test -f "${files[0]}" || exit 1
    uuid=${files[0]%.raw}
    uuid=${uuid##*.}
    [[ $uuid =~ ^[a-f0-9]{32}$ ]]
    cp --reflink=auto "${files[0]}" "$type.raw"
    truncate -s %4096 "$type.raw"
    cat > "definitions/2$order-$type.conf" <<EOF_A
[Partition]
Type=$type
SizeMinBytes=$size
SizeMaxBytes=$size
ReadOnly=yes
Label=$(jq -er --arg type "$type" '.[] | select(.type == $type).label' "$release/partitions.json")
UUID=$uuid
CopyBlocks=/$type.raw
EOF_A
    cat > "definitions/3$order-$type.conf" <<EOF_B
[Partition]
Type=$type
SizeMinBytes=$size
SizeMaxBytes=$size
Label=_empty
EOF_B
    if [[ $type != *-sig ]]; then echo NoAuto=yes >> "definitions/3$order-$type.conf"; fi
}
slot 0 usr-x86-64 "${slotGiB}G"
slot 1 usr-x86-64-verity "$((slotGiB * 16))M"
slot 2 usr-x86-64-verity-sig 16K

TMPDIR="$work" systemd-repart --definitions="$work/definitions" --root="$work" --size=auto \
    --offline=yes --dry-run=no --empty=create --seed=random "$image"
