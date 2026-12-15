#!/usr/bin/env bash
set -euo pipefail

mkdir usb
cd usb
bash "${tests:?}/firmware.sh" "${firmware:?}/OVMF_VARS.fd" ../keys/db.crt
offset=$(sfdisk --json ../usb.raw | jq '.partitiontable | .sectorsize * .partitions[0].start')
mcopy -i "../usb.raw@@$offset" ::EFI/BOOT/BOOTX64.EFI installer.efi
sbverify --cert ../keys/db.crt installer.efi
ukify inspect installer.efi --json=short | jq -e '
  .".pcrsig" == null and .".pcrpkey" == null and
  (.".cmdline".text | contains("rd.systemd.unit=image-install.service"))
' >/dev/null
ukify inspect ../release/zen_1.efi --json=short |
  jq -e '.".pcrsig" != null and .".pcrpkey" != null' >/dev/null

# Keep both disks connected. The two copies have identical /usr UUIDs.
truncate -s 16G target.raw
boot() {
  timeout -k 5 2m bash "$tests/boot.sh" "$firmware/OVMF_CODE.fd" \
    -m 4096 -smp 2 -nic none -display none -no-reboot \
    -device qemu-xhci -drive if=none,format=raw,file=../usb.raw,id=usb,readonly=on \
    -device usb-storage,drive=usb,bootindex="$1" \
    -drive if=none,format=raw,file=target.raw,id=target \
    -device virtio-blk-pci,drive=target,bootindex="$((3 - $1))"
}

mkfifo replies
exec 3<>replies
answer() {
  until grep -qF "$1" "$log"; do kill -0 "$pid"; sleep .2; done
  printf '%s\n' "$2" >&3
}
install() {
  local log=$1 pid
  : > "$log"
  boot 1 <&3 >"$log" 2>&1 &
  pid=$!
  answer 'Destination disk' /dev/vda
  answer 'Swap in GiB' 2
  answer 'Type ERASE' "$2"
  answer 'Press Enter' ''
  wait "$pid"
}
install cancel.log 'ERASE /dev/sda'
grep -F 'Confirmation did not match' cancel.log
test "$(stat -c %b target.raw)" = 0
install install.log 'ERASE /dev/vda'
grep -F 'Installed zen_1 on /dev/vda' install.log
boot 2 </dev/null >first.log 2>&1
grep -F ']: PASS 1 first' first.log
