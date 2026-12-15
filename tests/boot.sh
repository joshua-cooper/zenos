#!/usr/bin/env bash
set -euo pipefail
exec 9>vm.lock
flock -n 9 || { echo 'This VM is already running' >&2; exit 1; }
firmware=$1
shift
if [[ ${VM_TPM:-yes} == yes ]]; then
    mkdir -p tpm
    rm -f tpm/socket
    swtpm socket --tpm2 --tpmstate dir=tpm --ctrl type=unixio,path=tpm/socket --terminate &
    pid=$!
    trap 'kill "$pid" 2>/dev/null || true' EXIT
    for _ in {1..100}; do [[ -S tpm/socket ]] && break; sleep .02; done
    set -- -chardev socket,id=tpm,path=tpm/socket -tpmdev emulator,id=tpm0,chardev=tpm \
        -device tpm-crb,tpmdev=tpm0 "$@"
fi
if [[ ! -e uuid ]]; then uuidgen > uuid; fi
qemu-system-x86_64 -machine q35,accel=kvm,smm=on,kernel-irqchip=split -cpu host \
    -uuid "$(<uuid)" \
    -object main-loop,id=main,thread-pool-min=2 \
    -global driver=cfi.pflash01,property=secure,value=on \
    -drive if=pflash,format=raw,readonly=on,file="$firmware" \
    -drive if=pflash,format=raw,file=vars.fd \
    -monitor unix:monitor,server=on,wait=off -serial stdio "$@"
if [[ -n ${pid:-} ]]; then wait "$pid"; fi
trap - EXIT
