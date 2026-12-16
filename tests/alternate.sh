#!/usr/bin/env bash
set -euo pipefail
mkdir alternate
cd alternate
bash "${generateKeys:?}" backup "VM backup" 2
"${signFirst:?}" --alternate backup ../keys release
"${signFourth:?}" --alternate ../keys backup update
"${assembleFirst:?}" ../keys/verity.crt release disk.raw 2
truncate -s 16G disk.raw
sfdisk --relocate gpt-bak-std disk.raw
mkfs.ext4 -q -d update -F update.raw 800M
truncate -s 1M recovery.raw
bash "${tests:?}/firmware.sh" "${firmware:?}/OVMF_VARS.fd" ../keys/db.crt
virt-fw-vars --no-microsoft --secure-boot -i vars.fd -o both.fd \
    --add-db 3f2f50ce-7f57-43ca-94d6-b922209a1470 backup/db.crt
mv both.fd vars.fd

boot() {
    timeout -k 5s 3m bash "$tests/boot.sh" "$firmware/OVMF_CODE.fd" \
        -m 4096 -smp 2 -nic none -display none -no-reboot \
        -drive if=virtio,format=raw,file=disk.raw "$@" </dev/null
}
boot -drive if=virtio,format=raw,file=update.raw,readonly=on \
    -drive if=virtio,format=raw,file=recovery.raw >switch.log 2>&1
grep -F ']: PASS switch signer' switch.log
boot -drive if=virtio,format=raw,file=recovery.raw,readonly=on >recover.log 2>&1
grep -F ']: PASS new signer' recover.log
boot >cold.log 2>&1
grep -F ']: PASS new TPM enrollment' cold.log
