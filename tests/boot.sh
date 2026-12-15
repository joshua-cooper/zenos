#!/usr/bin/env bash
set -euo pipefail
mkdir -p tpm
swtpm socket --tpm2 --tpmstate dir=tpm --ctrl type=unixio,path=tpm/socket --terminate &
pid=$!
trap 'kill "$pid" 2>/dev/null || true' EXIT
for _ in {1..100}; do [[ -S tpm/socket ]] && break; sleep .02; done
qemu-system-x86_64 -machine q35,accel=kvm,smm=on -cpu host,phys-bits=40 -m 4096 -smp 4 \
    -global driver=cfi.pflash01,property=secure,value=on \
    -drive if=pflash,format=raw,readonly=on,file="$1" \
    -drive if=pflash,format=raw,file=vars.fd \
    -drive if=virtio,format=raw,file="$2" \
    -chardev socket,id=tpm,path=tpm/socket -tpmdev emulator,id=tpm0,chardev=tpm \
    -device tpm-crb,tpmdev=tpm0 -monitor unix:monitor,server=on,wait=off -nic none -display none -serial stdio -no-reboot
