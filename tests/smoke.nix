{
  pkgs,
  guest,
  next,
  third,
}:
pkgs.writeShellApplication {
  name = "smoke";
  runtimeInputs = with pkgs; [
    coreutils
    diffutils
    openssl
    python3
    python3Packages.virt-firmware
    util-linux
    qemu_kvm
    swtpm
    gnugrep
    e2fsprogs
    next.assemble
  ];
  text = ''
    umask 077
    mkdir "''${1:?usage: smoke NEW-TEST-DIRECTORY}"
    cd "$1"
    bash ${./keys.sh}
    ${guest.sign}/bin/sign-release keys release
    ${next.sign}/bin/sign-release keys next
    ${third.sign}/bin/sign-release keys third
    mkfs.ext4 -q -d next -F update.raw 800M
    mkfs.ext4 -q -d third -F reuse.raw 800M
    bash ${./firmware.sh} ${pkgs.OVMFFull.fd}/FV/OVMF_VARS.fd keys/db.crt
    boot() {
      local image=$1
      shift
      timeout -k 5s "''${limit:-3m}" bash ${./boot.sh} ${pkgs.OVMFFull.fd}/FV/OVMF_CODE.fd \
        -m 4096 -smp 2 -nic none -display none -no-reboot \
        -drive "if=virtio,format=raw,file=$image" "$@"
    }
    denied() {
      # A failed assertion leaves the guest waiting in the initrd.
      limit=25s boot ../installer.raw >"$1.log" 2>&1 || test "$?" = 124
      grep -F 'Assertion failed for Integrity Protection Setup for usr' "$1.log"
      if grep -Fq 'Starting Repartition Root Disk' "$1.log"; then exit 1; fi
      sfdisk --json ../installer.raw | cmp original -
    }
    # A separate installer VM writes the test disk through a block device.
    mkfs.ext4 -q -F disk.raw 16G
    mkdir live
    (
      cd live
      bash ${./firmware.sh} ${pkgs.OVMFFull.fd}/FV/OVMF_VARS.fd ../keys/db.crt
      mkfs.ext4 -q -d ../release -F media.raw 800M
      assemble ../keys/verity.crt ../next installer.raw
      truncate -s 16G installer.raw
      sfdisk --relocate gpt-bak-std installer.raw
      mkdir untrusted
      (
        cd untrusted
        sfdisk --json ../installer.raw >original
        cp ${pkgs.OVMFFull.fd}/FV/OVMF_VARS.fd vars.fd
        chmod u+w vars.fd
        denied no-secure-boot
        cp ../vars.fd vars.fd
        VM_TPM=no denied no-tpm
      )
      boot installer.raw -drive if=virtio,format=raw,file=media.raw,readonly=on \
        -drive if=virtio,format=raw,file=../disk.raw >installer.log 2>&1
      grep -F 'Expected an unused' installer.log
      grep -F ']: PASS installer' installer.log
    )
    boot disk.raw >first.log 2>&1
    grep -F ']: PASS 1 first' first.log
    cp --reflink=auto disk.raw old.raw
    media=if=virtio,format=raw,file=update.raw,readonly=on
    boot disk.raw -drive "$media" >install.log 2>&1
    grep -F ']: PASS 1 again' install.log

    # Exhaust the new entry's boot attempts before blessing it.
    python3 ${./tamper.py} zen_2_verity_sig
    for attempt in 1 2 3; do
      boot disk.raw >"broken-$attempt.log" 2>&1
      grep -F 'CMS Verification failure' "broken-$attempt.log"
      if grep -Fq 'Starting Repartition Root Disk' "broken-$attempt.log"; then exit 1; fi
    done
    boot disk.raw >fallback.log 2>&1
    grep -F ']: PASS 1 again' fallback.log

    boot disk.raw -drive "$media" >repair.log 2>&1
    grep -F ']: PASS 1 again' repair.log
    boot disk.raw >after.log 2>&1
    grep -F ']: PASS 2 again' after.log
    grep -F "Marked boot as 'good'" after.log
    boot disk.raw >commit.log 2>&1
    grep -F ']: PASS 2 again' commit.log
    grep -F 'Finished Commit the booted image' commit.log

    # The pre-update disk contains the old ESP policy and LUKS header too.
    boot old.raw >replay.log 2>&1
    grep -F 'TPM policy does not match current system state' replay.log
    grep -F 'Failed to start Cryptography Setup for root' replay.log
    if grep -Fq ']: PASS' replay.log; then exit 1; fi

    # Reuse slot A, then offer the previous (correctly signed) release.
    boot disk.raw -drive if=virtio,format=raw,file=reuse.raw,readonly=on >reuse.log 2>&1
    grep -F ']: PASS 2 again' reuse.log
    boot disk.raw -drive "$media" >request.log 2>&1
    grep -F ']: PASS 3 again' request.log
    grep -F ']: PASS container' request.log
    grep -F 'Refusing to update 3 to 2' request.log
    boot disk.raw >reset.log 2>&1
    grep -F ']: PASS 3 first' reset.log
  '';
}
