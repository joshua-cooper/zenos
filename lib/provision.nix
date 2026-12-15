{
  config,
  pkgs,
  repart,
  swapDevice,
}:
let
  inherit (config.boot.initrd.systemd) package;
  udevadm = "${package}/bin/udevadm";
in
pkgs.writeShellScript "prepare-image-state" ''
  set -euo pipefail
  fail() {
    echo "$1" > /dev/console
    exit 1
  }

  # The ESP may appear before the LUKS links. Wait just for the
  # partitions on its disk before deciding this is a fresh install.
  esp=$(${udevadm} info --query=path /dev/disk/by-designator/esp)
  partitions=(/sys"''${esp%/*}"/*/partition)
  ${udevadm} wait --timeout=60 "''${partitions[@]%/partition}"

  # Preserve the existing geometry. During provisioning accept only a
  # decimal size from the ESP, never a configuration or command line.
  size=
  if [[ -b ${swapDevice} ]]; then
    size=$(${pkgs.util-linux}/bin/blockdev --getsize64 ${swapDevice})
  elif [[ -f /efi/loader/swap-gib ]]; then
    if ! IFS= read -r -n 6 size < /efi/loader/swap-gib || ! [[ $size =~ ^[1-9][0-9]{0,4}$ ]]; then
      fail "Invalid swap size in /efi/loader/swap-gib"
    fi
    size+=G
  fi
  if [[ $size ]]; then
    printf '[Partition]\nSizeMinBytes=%s\nSizeMaxBytes=%s\n' "$size" "$size" \
      > /run/repart.d/50-swap.conf.d/size.conf
  fi

  if test -b /dev/disk/by-designator/var-luks; then
    # Bound the untrusted file like a systemd credential. Missing or
    # unusable policy metadata requires recovery on an existing machine.
    policy=/efi/loader/pcrlock.json
    if [[ -f $policy && -s $policy ]] && (( $(${pkgs.coreutils}/bin/stat -c %s "$policy") <= 1024**2 )); then
      ${pkgs.coreutils}/bin/cp "$policy" /run/systemd/pcrlock.json
    fi
  elif test -b ${swapDevice}; then
    fail "Missing /var for this machine. After a board change, use REBIND on the installer."
  else
    # Check the actual disk and size override before reserving TPM NV
    # space. A failed first boot must not leak an index on every retry.
    SYSTEMD_LOG_LEVEL=warning ${repart} --seed="$1" --dry-run=yes >/dev/null ||
      fail "Cannot provision state. Check disk size and /efi/loader/swap-gib."

    # Generate our own NV index, even when the ESP already contains a policy.
    uki=$(${package}/bin/bootctl --esp-path=/efi --print-stub-path)
    ${config.system.build.imagePcrlock} /efi /run/systemd/pcrlock.json "$uki"
    ${config.system.build.imagePublishPolicy} /efi /run/systemd/pcrlock.json
  fi

  umask 077
  : > /run/repart/pwd.lock
  exec ${pkgs.openssl}/bin/openssl rand -out /run/repart/swap.key 64
''
