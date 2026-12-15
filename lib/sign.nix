{
  pkgs,
  payload,
  release,
}:
pkgs.writeShellApplication {
  name = "sign-release";
  runtimeInputs = with pkgs; [
    coreutils
    cpio
    openssl
    systemdUkify
    sbsigntool
    cryptsetup
  ];
  text = ''
    umask 077
    keys=$(realpath "''${1:?usage: sign-release KEYS OUTPUT}")
    mkdir "''${2:?provide a new output directory}"
    dest=$(realpath "$2")
    work=$(mktemp -d)
    trap 'rm -rf "$work"' EXIT
    cd "$work"

    # Embed one public certificate per role, even for combined PEM inputs.
    mkdir -p etc/verity.d
    openssl x509 -in "$keys/db.crt" -out db.crt
    openssl x509 -in "$keys/verity.crt" -out etc/verity.d/release.crt
    sign() {
      openssl cms -sign -binary -noattr -md sha256 -in "$1" \
        -inkey "$keys/verity.key" -signer etc/verity.d/release.crt -outform DER -out "$2"
    }
    sign ${payload}/usrhash hash.p7s
    cp ${payload}/payload.raw "${release}.raw"
    chmod u+w "${release}.raw"
    hash=$(cat ${payload}/usrhash)
    systemd-repart --offline=yes --dry-run=no --definitions=${payload}/repart.d \
      --seed="''${hash:0:32}" --join-signature="$hash:$work/hash.p7s" --certificate=etc/verity.d/release.crt \
      --split=yes --json=short "${release}.raw" > /dev/null
    veritysetup verify ${release}.usr-x86-64.*.raw ${release}.usr-x86-64-verity.*.raw "$hash"
    # repart trims trailing zeros on split. Overwrite the entire signature
    # slot, including any longer signature left by an older release.
    sig=(${release}.usr-x86-64-verity-sig.*.raw)
    test "$(stat -c %s "''${sig[0]}")" -le 16384
    truncate -s 16384 "''${sig[0]}"

    # Carry the trusted boot manager and the verity trust anchor in the UKI.
    ${pkgs.systemdUkify}/lib/systemd/systemd-sbsign sign --private-key="$keys/db.key" \
      --certificate=db.crt --output=BOOTX64.EFI ${payload}/boot.efi
    sbverify --cert db.crt BOOTX64.EFI
    cp ${payload}/usrhash etc/verity.d/usrhash
    printf '%s\n' BOOTX64.EFI db.crt etc/verity.d etc/verity.d/release.crt etc/verity.d/usrhash |
      cpio -o -H newc --owner=0:0 > trust.cpio
    ukify build --config=/dev/null --no-sign-kernel --stub=${payload}/stub.efi --linux=${payload}/linux \
      --initrd=${payload}/initrd --initrd=trust.cpio --uname="$(<${payload}/uname)" \
      --cmdline=@${payload}/cmdline --os-release=@${payload}/os-release \
      --tools=${pkgs.systemdUkify}/lib/systemd --pcr-banks=sha256 \
      --pcr-private-key="$keys/pcr.key" --phases=enter-initrd --sign-initrd-pcrs \
      --signtool=systemd-sbsign --secureboot-private-key="$keys/db.key" --secureboot-certificate=db.crt \
      --output="${release}.efi"
    sbverify --cert db.crt "${release}.efi"
    openssl pkey -in "$keys/pcr.key" -pubout -out pcr.pem
    artifacts=(${release}.usr-*.raw ${release}.efi BOOTX64.EFI pcr.pem)
    sha256sum "''${artifacts[@]}" > SHA256SUMS
    sign SHA256SUMS SHA256SUMS.p7s
    mv "''${artifacts[@]}" SHA256SUMS SHA256SUMS.p7s "$dest/"
  '';
}
