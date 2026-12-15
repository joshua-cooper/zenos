if (( $# < 3 || $# > 4 )); then
    echo "Usage: assemble CERT RELEASE NEW-IMAGE [SWAP-GIB]" >&2
    exit 1
fi
if (( $# == 4 )) && ! [[ $4 =~ ^[1-9][0-9]{0,4}$ ]]; then
    echo "Expected a swap size in GiB from 1 to 99999" >&2
    exit 1
fi
image=$(realpath -m "$3")
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
stage-release "$1" "$2" "$work/release"
cd "$work"

mkdir -p esp/EFI/{BOOT,Linux,systemd} esp/loader definitions
echo 'editor no' > esp/loader/loader.conf
if (( $# == 4 )); then echo "$4" > esp/loader/swap-gib; fi
cp release/BOOTX64.EFI esp/EFI/systemd/systemd-bootx64.efi
mv release/BOOTX64.EFI esp/EFI/BOOT/
mv "release/$name.efi" esp/EFI/Linux/
cat > definitions/10-esp.conf <<EOF_ESP
[Partition]
Type=esp
Format=vfat
CopyFiles=/esp:/
SizeMinBytes=1G
SizeMaxBytes=1G
EOF_ESP

slot() {
    local order=$1 type=$2 size=$3 suffix=$4 files uuid
    files=("release/$name.$type."*.raw)
    test "${#files[@]}" = 1 && test -f "${files[0]}" || exit 1
    uuid=${files[0]%.raw}
    uuid=${uuid##*.}
    [[ $uuid =~ ^[a-f0-9]{32}$ ]]
    mv "${files[0]}" "$type.raw"
    cat > "definitions/2$order-$type.conf" <<EOF_A
[Partition]
Type=$type
SizeMinBytes=$size
SizeMaxBytes=$size
ReadOnly=yes
Label=$name$suffix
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
slot 0 usr-x86-64 "${slotGiB}G" ""
slot 1 usr-x86-64-verity "$((slotGiB * 16))M" _verity
slot 2 usr-x86-64-verity-sig 16K _verity_sig

TMPDIR="$work" systemd-repart --definitions="$work/definitions" --root="$work" --size=auto \
    --offline=yes --dry-run=no --empty=create --seed=random "$image"
