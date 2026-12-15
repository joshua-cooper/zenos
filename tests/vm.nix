{ pkgs, image }:
let
  firmware = "${pkgs.OVMFFull.fd}/FV";
in
pkgs.writeShellApplication {
  name = "vm";
  runtimeInputs = with pkgs; [
    coreutils
    openssl
    systemdUkify
    python3Packages.virt-firmware
    util-linux
    qemu_kvm
    swtpm
    image.sign
    image.assemble
  ];
  text = ''
    umask 077
    dir=''${1:?usage: vm DIRECTORY}
    if [[ -e $dir ]]; then
      cd "$dir"
      test -f disk.raw && test -f vars.fd && test -s uuid && test -d tpm || {
        echo "Expected an existing VM or a new directory" >&2
        exit 1
      }
    else
      mkdir "$dir"
      cd "$dir"
      bash ${./keys.sh}
      sign-release keys release
      assemble keys/verity.crt release disk.raw
      truncate -s 200G disk.raw
      sfdisk --relocate gpt-bak-std disk.raw
      bash ${./firmware.sh} ${firmware}/OVMF_VARS.fd keys/db.crt
    fi
    exec bash ${./boot.sh} ${firmware}/OVMF_CODE.fd \
      -m 8192 -smp 4 -device intel-iommu -vga virtio -display "''${QEMU_DISPLAY:-gtk}" \
      -drive if=none,format=raw,file=disk.raw,id=root -device nvme,drive=root,serial=ZenVM \
      -device qemu-xhci -device usb-kbd -device usb-tablet -nic user,model=virtio-net-pci
  '';
}
