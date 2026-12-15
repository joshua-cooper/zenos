{ pkgs, guest }:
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
    guest.sign
    guest.assemble
  ];
  text = ''
    mkdir "''${1:?usage: smoke NEW-TEST-DIRECTORY}"
    cd "$1"
    umask 077
    bash ${./keys.sh}
    sign-release keys release
    assemble release disk.raw
    truncate -s 16G disk.raw
    bash ${./firmware.sh} ${pkgs.OVMFFull.fd}/FV/OVMF_VARS.fd keys/db.crt
    boot() {
      timeout 5m bash ${./boot.sh} ${pkgs.OVMFFull.fd}/FV/OVMF_CODE.fd disk.raw > "$1.log" 2>&1
    }
    for stage in first again; do
      boot "$stage"
      grep -F 'CMS Verification successful' "$stage.log"
      grep -F "PASS 1 $stage" "$stage.log"
    done
    python3 ${./tamper.py}
    boot tampered
    grep -F 'CMS Verification failure' tampered.log
    if grep -Fq 'Starting Repartition Root Disk' tampered.log; then exit 1; fi
  '';
}
