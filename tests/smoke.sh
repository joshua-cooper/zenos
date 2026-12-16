umask 077
mkdir "${1:?usage: smoke NEW-TEST-DIRECTORY}"
cd "$1"
bash "$generateKeys" keys "VM only" 2
"$signFirst" keys release usb.raw
bash "$tests/token.sh"
"$signThird" keys third
bash "$tests/verify.sh"
bash "$tests/alternate.sh"
bash "$tests/usb.sh"
mkfs.ext4 -q -d next -F update.raw 800M
mkfs.ext4 -q -d third -F reuse.raw 800M
bash "$tests/firmware.sh" "$firmware/OVMF_VARS.fd" keys/db.crt

boot() {
  local image=$1
  shift
  timeout -k 5s "${limit:-3m}" bash "$tests/boot.sh" "$firmware/OVMF_CODE.fd" \
    -m 4096 -smp 2 -nic none -display none -no-reboot \
    -drive "if=virtio,format=raw,file=$image" "$@" </dev/null
}

denied() {
  limit=40s boot disk.raw >"$1.log" 2>&1
  grep -Fm1 "$2" "$1.log"
  grep -F 'reboot: Power down' "$1.log"
  if grep -Fq 'Starting Repartition Root Disk' "$1.log"; then exit 1; fi
  sfdisk --json disk.raw | cmp original -
}

retired() {
  boot "before-$1.raw" >"retired-$1.log" 2>&1
  grep -F 'NV index referenced by token is missing' "retired-$1.log"
  grep -F 'Failed to start Cryptography Setup for var' "retired-$1.log"
  if grep -Fq ']: PASS' "retired-$1.log"; then exit 1; fi
}

check_slots() {
  sfdisk --json disk.raw | jq -e '
    [.partitiontable.partitions[] | select(.name | startswith("zen_"))] |
    length == 6 and all(.[]; .attrs == "GUID:60")
  ' >/dev/null
}

# A separate installer VM writes the test disk through a block device.
mkfs.ext4 -q -F disk.raw 16G
mkdir live
(
  cd live
  bash "$tests/firmware.sh" "$firmware/OVMF_VARS.fd" ../keys/db.crt
  mkfs.ext4 -q -d ../release -F media.raw 800M
  assemble ../keys/verity.crt ../next installer.raw
  truncate -s 16G installer.raw
  sfdisk --relocate gpt-bak-std installer.raw
  mkdir untrusted
  (
    cd untrusted
    cp --reflink=auto ../installer.raw disk.raw
    sfdisk --json disk.raw >original
    requirement='This image requires Secure Boot and a measured boot with TPM 2.0.'
    cp "$firmware/OVMF_VARS.fd" vars.fd
    chmod u+w vars.fd
    denied no-secure-boot "$requirement"
    cp ../vars.fd vars.fd
    VM_TPM=no denied no-tpm "$requirement"
    mv uuid saved-uuid
    echo 00000000-0000-0000-0000-000000000000 >uuid
    denied no-uuid 'This image requires a stable firmware UUID.'
    mv saved-uuid uuid
    python3 "$tests/tamper.py" zen_2
    denied bad-usr 'data block 0 is corrupted'
  )
  boot installer.raw -drive if=virtio,format=raw,file=media.raw,readonly=on \
    -drive if=virtio,format=raw,file=../disk.raw >installer.log 2>&1
  grep -F 'Expected an unused' installer.log
  grep -F 'Confirmation did not match' installer.log
  grep -F 'Expected a swap size' installer.log
  grep -F 'Disk too small' installer.log
  if grep -Fq 'Read-only file system' installer.log; then exit 1; fi
  grep -F ']: PASS installer' installer.log
)

sfdisk --json disk.raw | jq -e '
  [.partitiontable.partitions[].name] ==
    ["esp", "zen_1", "zen_1_verity", "zen_1_verity_sig", "_empty", "_empty", "_empty"]
' >/dev/null
boot disk.raw >first.log 2>&1
grep -F ']: PASS 1 first' first.log
cp --reflink=auto disk.raw before-reseal.raw
boot disk.raw >reseal.log 2>&1
grep -F 'Cannot verify installed EFI file /boot/EFI/Linux/zen_1.efi' reseal.log
grep -F 'Finish image-reseal before updating or resetting' reseal.log
grep -F ']: PASS reseal' reseal.log
grep -F 'Removed NV index' reseal.log
grep -F ']: PASS 1 again' reseal.log
retired reseal

cp --reflink=auto disk.raw old.raw
media=if=virtio,format=raw,file=update.raw,readonly=on
# Installed geometry must survive the loss of the provisioning hint.
offset=$(sfdisk --json disk.raw | jq '.partitiontable | .sectorsize * .partitions[0].start')
esp=disk.raw@@$offset
mren -i "$esp" ::/loader/swap-gib ::/loader/swap-backup
boot disk.raw -drive "$media" >install.log 2>&1
grep -F 'Running zen 1. Signed release 2.' install.log
grep -F ']: PASS 1 again' install.log
check_slots
mren -i "$esp" ::/loader/swap-backup ::/loader/swap-gib

# Reproduce the temporary EFI filename left by an interrupted acquisition.
mren -i "$esp" ::/EFI/Linux/zen_2+3-0.efi ::/EFI/Linux/.sysupdate.partial.zen_2+3-0.efi
boot disk.raw -drive "$media" >retry.log 2>&1
grep -F ']: PASS 1 again' retry.log
check_slots

# Exhaust the new entry's boot attempts before blessing it.
python3 "$tests/tamper.py" zen_2_verity_sig
for attempt in 1 2 3; do
  boot disk.raw >"broken-$attempt.log" 2>&1
  grep -F 'CMS Verification failure' "broken-$attempt.log"
  if grep -Fq 'Starting Repartition Root Disk' "broken-$attempt.log"; then exit 1; fi
done
boot disk.raw >fallback.log 2>&1
grep -F ']: PASS 1 again' fallback.log

boot disk.raw -drive "$media" >repair.log 2>&1
grep -F ']: PASS 1 again' repair.log

# A UKI with a lost signature cannot be relied on for the next boot.
mcopy -i "$esp" ::/loader/pcrlock.json before-check.json
cp --reflink=auto disk.raw unsigned.raw
echo fail | mcopy -i "unsigned.raw@@$offset" - ::/loader/drop-signature
boot unsigned.raw >unsigned.log 2>&1
grep -F 'Cannot verify installed EFI file /boot/EFI/Linux/zen_2+2-1.efi' unsigned.log
mcopy -i "unsigned.raw@@$offset" ::/loader/pcrlock.json - | cmp before-check.json -
mdir -i "unsigned.raw@@$offset" ::/EFI/Linux/zen_2+2-1.efi >/dev/null

# Damage data outside the filesystem header. A failed full verification
# must leave the previous release authorized even after a healthy boot.
python3 "$tests/tamper.py" zen_2 8388608
boot disk.raw >incomplete.log 2>&1
grep -F 'Verification failed at position 8388608.' incomplete.log
grep -F 'Retaining the previous TPM policy' incomplete.log
mcopy -i "$esp" ::/loader/pcrlock.json - | cmp before-check.json -
mdir -i "$esp" ::/EFI/Linux/zen_2+2-1.efi >/dev/null
python3 "$tests/tamper.py" zen_2 8388608

# Reach userspace but fail its health check. The entry must stay counted.
echo fail | mcopy -i "$esp" - ::/loader/fail-health
boot disk.raw >unhealthy.log 2>&1
grep -F 'Health check: 1 units have failed' unhealthy.log
mdir -i "$esp" ::/EFI/Linux/zen_2+1-2.efi >/dev/null
mdel -i "$esp" ::/loader/fail-health

boot disk.raw >after.log 2>&1
grep -F ']: PASS 2 again' after.log
grep -F "Marked boot as 'good'" after.log
# The entry is now uncounted but the TPM still accepts either slot.
python3 "$tests/tamper.py" zen_2 8388608
boot disk.raw >interrupted.log 2>&1
grep -F 'Verification failed at position 8388608.' interrupted.log
mcopy -i "$esp" ::/loader/pcrlock.json - | cmp before-check.json -
python3 "$tests/tamper.py" zen_2 8388608
boot disk.raw >commit.log 2>&1
grep -F ']: PASS 2 again' commit.log
grep -F 'Finished Commit the booted image' commit.log

# The pre-update disk contains the old ESP policy and LUKS header too.
boot old.raw >replay.log 2>&1
grep -F 'TPM policy does not match current system state' replay.log
grep -F 'Failed to start Cryptography Setup for var' replay.log
if grep -Fq ']: PASS' replay.log; then exit 1; fi

# Reuse slot A, then offer the previous (correctly signed) release.
boot disk.raw -drive if=virtio,format=raw,file=reuse.raw,readonly=on >reuse.log 2>&1
grep -F ']: PASS 2 again' reuse.log
check_slots
boot disk.raw -drive "$media" >request.log 2>&1
grep -F ']: PASS 3 again' request.log
grep -F ']: PASS container' request.log
grep -F 'Refusing to update 3 to 2' request.log
grep -F 'Factory reset cancelled.' request.log
grep -F 'Removed NV index' request.log
cp --reflink=auto disk.raw before-reset.raw
boot disk.raw >reset.log 2>&1
grep -F ']: PASS 3 first' reset.log
retired reset

# Check shutdown too. The guest probe exits before encrypted state closes.
if grep -Ei 'ordering cycle|failed to deactivate|failed to unmount|crypt_resize\(\) failed' \
  ./*.log live/installer.log usb/first.log; then exit 1; fi
