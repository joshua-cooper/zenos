{ pkgs, slotGiB }:
pkgs.writeShellApplication {
  name = "stage-release";
  runtimeInputs = with pkgs; [
    coreutils
    curl
    openssl
  ];
  text = ''
    umask 077
    cert=$(realpath -e -- "''${1:?usage: stage-release CERT SOURCE OUTPUT}")
    src=''${2:?missing release directory or HTTPS URL}
    if [[ $src != https://* ]]; then src=$(realpath -e -- "$src"); fi
    mkdir -- "''${3:?missing output directory}"
    cd -- "$3"

    fetch() {
      # Bound a response even if its origin ignores the signed manifest.
      local max
      case "$1" in
        *.usr-x86-64.*.raw) max=$((${toString slotGiB} * 1024**3)) ;;
        *.usr-x86-64-verity.*.raw) max=$((${toString slotGiB} * 16 * 1024**2)) ;;
        *.efi|BOOTX64.EFI) max=$((512 * 1024**2)) ;;
        *) max=65536 ;;
      esac
      if [[ $src == https://* ]]; then
        curl --disable --fail --show-error --silent --location --proto '=https' \
          --max-filesize "$max" --connect-timeout 30 --speed-limit 1024 --speed-time 60 \
          --output "$1" -- "$src/$1"
      else
        if [[ ! -f $src/$1 || -L $src/$1 ]] || (( $(stat -c %s -- "$src/$1") > max )); then
          echo "Invalid or oversized release file: $1" >&2
          exit 1
        fi
        cp --reflink=auto -- "$src/$1" "$1"
      fi
    }

    fetch SHA256SUMS
    fetch SHA256SUMS.p7s
    openssl cms -verify -binary -inform DER -in SHA256SUMS.p7s -content SHA256SUMS \
      -nointern -noverify -certfile "$cert" -out /dev/null

    # Pass only signed files to repart and sysupdate, even if the source
    # directory also contains other releases or changes while we copy it.
    while read -r hash file; do
      [[ $hash =~ ^[0-9a-f]{64}$ && $file =~ ^[a-zA-Z0-9][a-zA-Z0-9._-]*$ ]] || exit 1
      fetch "$file"
    done < SHA256SUMS
    sha256sum --strict --check SHA256SUMS
  '';
}
