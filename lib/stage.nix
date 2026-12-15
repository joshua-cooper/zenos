{ pkgs, sizes }:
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
      local max size
      case "$1" in
        *.usr-x86-64.*.raw) max=$((${toString sizes.usr} * 1024**2)) ;;
        *.usr-x86-64-verity.*.raw) max=$((${toString sizes.verity} * 1024**2)) ;;
        *.efi|BOOTX64.EFI) max=$((512 * 1024**2)) ;;
        *) max=65536 ;;
      esac
      if [[ $src == https://* ]]; then
        curl --disable --globoff --fail --show-error --silent --location --proto '=https' \
          --max-filesize "$max" --connect-timeout 30 --speed-limit 1024 --speed-time 60 \
          --output "$1" -- "$src/$1"
      else
        size=$(stat -c %s -- "$src/$1")
        if [[ ! -f $src/$1 || -L $src/$1 ]] || (( size > max )); then
          echo "Invalid or oversized release file: $1" >&2
          exit 1
        fi
        # Bound the read even if a file grows or is replaced after stat.
        dd if="$src/$1" of="$1" bs=1M count="''${size}B" \
          iflag=fullblock,nofollow,nonblock status=none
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
