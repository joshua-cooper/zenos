{ pkgs, sizes }:
{
  inputs = with pkgs; [
    coreutils
    curl
    openssl
  ];
  script = ''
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
          --output "$staging/$1" -- "$src/$1"
      else
        size=$(stat -c %s -- "$src/$1")
        if [[ ! -f $src/$1 || -L $src/$1 ]] || (( size > max )); then
          echo "Invalid or oversized release file: $1" >&2
          exit 1
        fi
        # Bound the read even if a file grows or is replaced after stat.
        dd if="$src/$1" of="$staging/$1" bs=1M count="''${size}B" \
          iflag=fullblock,nofollow,nonblock status=none
      fi
    }

    # Authenticate the file list once, before deciding whether to download.
    read_manifest() {
      local hash file
      src=''${2:?missing release directory or HTTPS URL}
      staging=$3
      mkdir -m 700 -- "$staging"
      fetch SHA256SUMS
      fetch SHA256SUMS.p7s
      openssl cms -verify -binary -inform DER -in "$staging/SHA256SUMS.p7s" \
        -content "$staging/SHA256SUMS" -nointern -noverify -certfile "$1" -out /dev/null

      artifacts=()
      while read -r hash file; do
        [[ $hash =~ ^[0-9a-f]{64}$ && $file =~ ^[a-zA-Z0-9][a-zA-Z0-9._-]*$ ]] || exit 1
        artifacts+=("$file")
      done < "$staging/SHA256SUMS"
    }

    # Pass only signed files to repart and sysupdate, even if the source
    # directory also contains other releases or changes while we copy it.
    stage_files() {
      local file
      for file in "''${artifacts[@]}"; do fetch "$file"; done
      (cd "$staging" && sha256sum --strict --check SHA256SUMS)
    }
  '';
}
