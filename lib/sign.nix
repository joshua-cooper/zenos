{
  pkgs,
  config,
  payload,
  id,
  version,
}:
let
  inherit (config.boot.uki.settings) UKI;
  release = "${id}_${version}";
in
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
    keys=$(realpath "''${1:?usage: sign-release KEYS OUTPUT}")
    mkdir "''${2:?provide a new output directory}"
    dest=$(realpath "$2")
    work=$(mktemp -d)
    trap 'rm -rf "$work"' EXIT
    cd "$work"

    sign() {
      openssl cms -sign -binary -noattr -md sha256 -in "$1" \
        -inkey "$keys/verity.key" -signer "$keys/verity.crt" -outform DER -out "$2"
    }
    sign ${payload}/usrhash hash.p7s
    cp ${payload}/payload.raw "${release}.raw"
    chmod u+w "${release}.raw"
    hash=$(cat ${payload}/usrhash)
    systemd-repart --offline=yes --dry-run=no --definitions=${payload.definitions} \
      --seed="''${hash:0:32}" --join-signature="$hash:$work/hash.p7s" --certificate="$keys/verity.crt" \
      --split=yes --json=short "${release}.raw" > /dev/null
    veritysetup verify ${release}.usr-x86-64.*.raw ${release}.usr-x86-64-verity.*.raw "$hash"
    # repart trims trailing zeros on split. Overwrite the entire signature
    # slot, including any longer signature left by an older release.
    sig=(${release}.usr-x86-64-verity-sig.*.raw)
    test "$(stat -c %s "''${sig[0]}")" -le 16384
    truncate -s 16384 "''${sig[0]}"

    # Carry the trusted boot manager and the verity trust anchor in the UKI.
    sbsign --key "$keys/db.key" --cert "$keys/db.crt" --output BOOTX64.EFI \
      ${config.systemd.package}/lib/systemd/boot/efi/systemd-bootx64.efi
    sbverify --cert "$keys/db.crt" BOOTX64.EFI
    cp "$keys/db.crt" db.crt
    install -Dm644 "$keys/verity.crt" etc/verity.d/release.crt
    cp ${payload}/usrhash etc/verity.d/usrhash
    printf '%s\n' BOOTX64.EFI db.crt etc/verity.d etc/verity.d/release.crt etc/verity.d/usrhash |
      cpio -o -H newc --owner=0:0 > trust.cpio
    ukify build --config=/dev/null --no-sign-kernel --stub=${UKI.Stub} --linux=${UKI.Linux} \
      --initrd=${UKI.Initrd} --initrd=trust.cpio --uname=${UKI.Uname} \
      --cmdline=${pkgs.lib.escapeShellArg UKI.Cmdline}" rd.usrhash=$hash rd.systemd.verity_usr_options=tpm2-measure-nvpcr=yes" --os-release=${UKI.OSRelease} \
      --tools=${pkgs.systemdUkify}/lib/systemd --pcr-banks=sha256 \
      --pcr-private-key="$keys/pcr.key" --phases=enter-initrd --sign-initrd-pcrs \
      --secureboot-private-key="$keys/db.key" --secureboot-certificate="$keys/db.crt" \
      --output="${release}.efi"
    sbverify --cert "$keys/db.crt" "${release}.efi"
    openssl pkey -in "$keys/pcr.key" -pubout -out pcr.pem
    artifacts=(${release}.usr-*.raw ${release}.efi BOOTX64.EFI pcr.pem)
    sha256sum "''${artifacts[@]}" > SHA256SUMS
    sign SHA256SUMS SHA256SUMS.p7s
    mv "''${artifacts[@]}" SHA256SUMS SHA256SUMS.p7s "$dest/"
  '';
}
