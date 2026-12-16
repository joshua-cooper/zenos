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
    mode=disk
    if [[ ''${1:-} == --usb || ''${1:-} == --share-update ]]; then
      mode=$1
      shift
    fi
    if (( $# != 1 )) || [[ $1 == -* ]]; then
      echo "usage: vm [--usb | --share-update] DIRECTORY" >&2
      exit 1
    fi
    dir=$1
    if [[ -e $dir ]]; then
      cd "$dir"
      test -f disk.raw && test -f vars.fd && test -s uuid && test -d tpm || {
        echo "Expected an existing VM or a new directory" >&2
        exit 1
      }
    elif [[ $mode == --share-update ]]; then
      echo "Use --share-update with an existing VM" >&2
      exit 1
    else
      mkdir "$dir"
      cd "$dir"
      bash ${../lib/keys.sh} keys "VM only" 2
      if [[ $mode == --usb ]]; then
        sign-release keys release usb.raw
        truncate -s "''${VM_DISK_SIZE:-200G}" disk.raw
      else
        sign-release keys release
        assemble keys/verity.crt release disk.raw
        truncate -s 200G disk.raw
        sfdisk --relocate gpt-bak-std disk.raw
      fi
      bash ${./firmware.sh} ${firmware}/OVMF_VARS.fd keys/db.crt
    fi
    media=()
    if [[ $mode == --usb ]]; then
      if [[ ! -f usb.raw ]]; then
        echo "Use --usb with a new directory or an existing USB test VM" >&2
        exit 1
      fi
      media=(-drive "if=none,format=raw,file=usb.raw,id=usb" -device "usb-storage,drive=usb,bootindex=1")
    elif [[ $mode == --share-update ]]; then
      # Share the candidate only. The VM's keys and TPM state stay private.
      if [[ -L update || ! -f update/SHA256SUMS.p7s ]]; then
        echo "Sign a release into this VM's update directory first" >&2
        exit 1
      fi
      media=(-virtfs "local,path=update,mount_tag=release,security_model=mapped-xattr,readonly=on")
    fi
    # Match the Framework's s2idle. The standard VGA device retains its
    # framebuffer on resume. Keep guest audio isolated from the host.
    exec bash ${./boot.sh} ${firmware}/OVMF_CODE.fd \
      -m 8192 -smp 4 -device intel-iommu -vga "''${VM_VGA:-std}" -display "''${QEMU_DISPLAY:-gtk}" \
      -global ICH9-LPC.disable_s3=1 -audiodev none,id=audio -device intel-hda -device hda-duplex,audiodev=audio \
      -device qemu-xhci -device virtio-tablet-pci -nic user,model=virtio-net-pci \
      -drive if=none,format=raw,file=disk.raw,id=root -device pcie-root-port,id=nvmeport \
      -device nvme,bus=nvmeport,drive=root,serial=ZenVM,bootindex=2 \
      "''${media[@]}"
  '';
}
