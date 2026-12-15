{
  pkgs,
  guest,
  next,
}:
pkgs.writeShellApplication {
  name = "smoke";
  runtimeInputs = with pkgs; [
    coreutils
    openssl
    python3
    python3Packages.virt-firmware
    util-linux
    qemu_kvm
    swtpm
    gnugrep
    e2fsprogs
    guest.assemble
  ];
  text = ''
    mkdir "''${1:?usage: smoke NEW-TEST-DIRECTORY}"
    cd "$1"
    umask 077
    bash ${./keys.sh}
    ${guest.sign}/bin/sign-release keys release
    ${next.sign}/bin/sign-release keys next
    mkfs.ext4 -q -d next -F update.raw 800M
    assemble release disk.raw
    truncate -s 16G disk.raw
    bash ${./firmware.sh} ${pkgs.OVMFFull.fd}/FV/OVMF_VARS.fd keys/db.crt
    boot() {
      timeout 6m bash ${./boot.sh} ${pkgs.OVMFFull.fd}/FV/OVMF_CODE.fd disk.raw "$@"
    }
    boot >first.log 2>&1
    grep -F ']: PASS 1 first' first.log
    boot -drive if=virtio,format=raw,file=update.raw,readonly=on >install.log 2>&1
    grep -F ']: PASS 1 again' install.log
    boot >after.log 2>&1
    grep -F ']: PASS 2 again' after.log
    grep -F "Marked boot as 'good'" after.log
    boot >reset.log 2>&1
    grep -F ']: PASS 2 first' reset.log
    python3 ${./tamper.py} zen_2_verity_sig
    boot >tampered.log 2>&1
    grep -F 'CMS Verification failure' tampered.log
    if grep -Fq 'Starting Repartition Root Disk' tampered.log; then exit 1; fi
  '';
}
