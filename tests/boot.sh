#!/usr/bin/env bash
set -euo pipefail
mkdir -p tpm
rm -f tpm/socket
swtpm socket --tpm2 --tpmstate dir=tpm --ctrl type=unixio,path=tpm/socket --terminate &
pid=$!
trap 'kill "$pid" 2>/dev/null || true' EXIT
for _ in {1..100}; do [[ -S tpm/socket ]] && break; sleep .02; done
firmware=$1
image=$2
shift 2
if [[ ! -e uuid ]]; then uuidgen > uuid; fi
qemu-system-x86_64 -machine q35,accel=kvm,smm=on,kernel-irqchip=split -cpu host -m 4096 -smp 2 \
    -uuid "$(<uuid)" \
    -object main-loop,id=main,thread-pool-min=2 \
    -global driver=cfi.pflash01,property=secure,value=on \
    -drive if=pflash,format=raw,readonly=on,file="$firmware" \
    -drive if=pflash,format=raw,file=vars.fd \
    -drive if=virtio,format=raw,file="$image" \
    -chardev socket,id=tpm,path=tpm/socket -tpmdev emulator,id=tpm0,chardev=tpm \
    -device tpm-crb,tpmdev=tpm0 -monitor unix:monitor,server=on,wait=off -nic none -display none -serial stdio -no-reboot "$@"
wait "$pid"
trap - EXIT
