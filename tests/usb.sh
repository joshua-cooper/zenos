#!/usr/bin/env bash
set -euo pipefail

mkdir usb
cd usb
bash "${tests:?}/firmware.sh" "${firmware:?}/OVMF_VARS.fd" ../keys/db.crt
offset=$(sfdisk --json ../usb.raw | jq '.partitiontable | .sectorsize * .partitions[0].start')
mcopy -i "../usb.raw@@$offset" ::db.cer db.cer
openssl x509 -in ../keys/db.crt -outform DER | cmp - db.cer
mtype -i "../usb.raw@@$offset" ::README.TXT | grep -F 'APPEND db.cer'
mcopy -i "../usb.raw@@$offset" ::EFI/BOOT/BOOTX64.EFI installer.efi
sbverify --cert ../keys/db.crt installer.efi
ukify inspect installer.efi --json=short | jq -e '
  .".pcrsig" == null and .".pcrpkey" == null and
  (.".cmdline".text | contains("rd.systemd.unit=image-install.service"))
' >/dev/null
ukify inspect ../release/zen_1.efi --json=short |
  jq -e '.".pcrsig" != null and .".pcrpkey" != null' >/dev/null

# Simulate writing to a larger, writable USB drive. Keep it connected
# on first boot, when both disks have identical /usr UUIDs.
cp --reflink=auto ../usb.raw disk.raw
truncate -s 4G disk.raw
truncate -s 9G target.raw
boot() {
  timeout -k 5 2m bash "$tests/boot.sh" "$firmware/OVMF_CODE.fd" \
    -m 4096 -smp 2 -nic none -display none -no-reboot \
    -device qemu-xhci -drive if=none,format=raw,file=disk.raw,id=usb \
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
dialog() {
  local log=$1 pid
  shift
  : > "$log"
  boot 1 <&3 >"$log" 2>&1 &
  pid=$!
  while (( $# )); do answer "$1" "$2"; shift 2; done
  answer 'Press Enter' ''
  wait "$pid"
}

# Test the exact PCR bank required for the signed initrd policy.
mkdir tpm
swtpm_setup --tpm2 --tpmstate "$PWD/tpm" --pcr-banks sha384 --logfile setup.log
dialog bank.log 'Destination disk' /dev/vda
grep -F 'A TPM with an active SHA-256 bank is required' bank.log
mv tpm tpm-sha384

# Keep SHA-256 active but remove TPM2_CC_PolicyAuthorizeNV (0x192).
profile=$(swtpm socket --tpm2 --print-profiles | jq -c '
  .AvailableProfiles[] | select(.Name == "custom") |
  {Name, Commands: (.Commands | sub("0x17a-0x193"; "0x17a-0x191,0x193"))}
')
mkdir tpm
swtpm_setup --tpm2 --tpmstate "$PWD/tpm" --pcr-banks sha256 --profile "$profile" --logfile setup.log
dialog obsolete.log 'Destination disk' /dev/vda
grep -F 'must support SHA-256 and PolicyAuthorizeNV' obsolete.log
mv tpm tpm-obsolete

# An extra credential changes PCR 12 without invalidating Secure Boot.
esp="disk.raw@@$offset"
mmd -i "$esp" ::EFI/BOOT/BOOTX64.EFI.extra.d
echo test | mcopy -i "$esp" - ::EFI/BOOT/BOOTX64.EFI.extra.d/test.cred
dialog measurement.log 'Destination disk' /dev/vda
grep -F 'Cannot validate TPM measurements. Disk unchanged.' measurement.log
mdel -i "$esp" ::EFI/BOOT/BOOTX64.EFI.extra.d/test.cred

dialog check.log 'Destination disk' CHECK
grep -F 'Firmware db and USB match the signed installer' check.log
grep -F "$(sha256sum db.cer)" check.log
grep -F 'Installer, Secure Boot and TPM checks passed. No disk selected.' check.log
test "$(stat -c %b target.raw)" = 0

# A valid signing key alone cannot satisfy a signed firmware reference.
mv disk.raw generic.raw
"${signFirst:?}" ../keys pinned disk.raw "$(printf '%064d' 0)"
dialog firmware.log
grep -F 'differ from the signed reference' firmware.log
if grep -Fq 'Destination disk' firmware.log; then exit 1; fi
test "$(stat -c %b target.raw)" = 0
mv -f generic.raw disk.raw

# A replaced public certificate must stop the installer before disk selection.
openssl x509 -in ../keys/verity.crt -outform DER | mcopy -o -i "$esp" - ::db.cer
dialog certificate.log
grep -F 'USB db.cer does not match' certificate.log
if grep -Fq 'Destination disk' certificate.log; then exit 1; fi
test "$(stat -c %b target.raw)" = 0
mcopy -o -i "$esp" db.cer ::db.cer

# Leave the superblock intact to exercise the full media check.
python3 "$tests/tamper.py" zen_1 8388608
dialog corrupt.log
grep -F 'Verification failed' corrupt.log
if grep -Fq 'Destination disk' corrupt.log; then exit 1; fi
python3 "$tests/tamper.py" zen_1 8388608

dialog source.log 'Destination disk' /dev/sda
grep -F 'Expected an unused' source.log
rebind=('Destination disk' REBIND 'Installed disk' /dev/vda)
dialog missing.log "${rebind[@]}"
grep -F 'Expected one encrypted zen-var partition' missing.log
# Exercise the exact capacity the installer claims is enough.
dialog small.log 'Destination disk' /dev/vda 'Swap in GiB' 2
grep -F 'Disk too small' small.log
truncate -s "$(grep -oE '[0-9]+ bytes' small.log | cut -d' ' -f1)" target.raw
target=('Destination disk' /dev/vda 'Swap in GiB' 2 'Type ERASE')
dialog cancel.log "${target[@]}" 'ERASE /dev/sda'
grep -F 'Confirmation did not match' cancel.log
test "$(stat -c %b target.raw)" = 0
dialog install.log "${target[@]}" 'ERASE /dev/vda'
grep -F 'Installed zen_1 on /dev/vda' install.log
# Never adopt a stray ESP policy on an unprovisioned disk.
offset=$(sfdisk --json target.raw | jq '.partitiontable | .sectorsize * .partitions[0].start')
esp=target.raw@@$offset
sfdisk --json target.raw >unprovisioned
refuse_provisioning() {
  boot 2 </dev/null >"$1" 2>&1
  if grep -Fq 'Updated NV index' "$1"; then exit 1; fi
  sfdisk --json target.raw | cmp unprovisioned -
}

# A directory would swallow the policy and prevent the next unlock.
mmd -i "$esp" ::/loader/pcrlock.json
refuse_provisioning policy-path.log
grep -F 'Cannot stage the TPM policy' policy-path.log
mrd -i "$esp" ::/loader/pcrlock.json
echo broken | mcopy -i "$esp" - ::/loader/pcrlock.json

# Invalid first-boot sizes must fail before pcrlock allocates an NV index.
for size in invalid 99999; do
  echo "$size" | mcopy -o -i "$esp" - ::/loader/swap-gib
  refuse_provisioning "swap-$size.log"
  test "$(mtype -i "$esp" ::/loader/pcrlock.json)" = broken
done
grep -F 'Invalid swap size' swap-invalid.log
grep -F "Can't fit requested partitions" swap-99999.log
echo 2 | mcopy -o -i "$esp" - ::/loader/swap-gib
boot 2 </dev/null >first.log 2>&1
grep -F ']: PASS 1 first' first.log

# Simulate a disk from another board. Only its var UUID should change.
sfdisk --json target.raw >enrolled
part=$(jq -er '.partitiontable.partitions | map(.name) | index("zen-var") + 1' enrolled)
sfdisk --part-uuid target.raw "$part" "$(uuidgen)"
sfdisk --json target.raw >moved
boot 2 </dev/null >foreign.log 2>&1
grep -F 'Missing /var for this machine' foreign.log
sfdisk --json target.raw | cmp moved -
dialog abort.log "${rebind[@]}" 'Type REBIND' 'ERASE /dev/vda'
grep -F 'Confirmation did not match' abort.log
sfdisk --json target.raw | cmp moved -
dialog rebind.log "${rebind[@]}" 'Type REBIND' 'REBIND /dev/vda'
grep -F 'Reconnected /var' rebind.log
sfdisk --json target.raw | cmp enrolled -
boot 2 </dev/null >recovered.log 2>&1
grep -F ']: PASS 1 again' recovered.log
