{ pkgs }:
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
      if [[ $src == https://* ]]; then
        curl --disable --fail --show-error --silent --location --proto '=https' \
          --output "$1" -- "$src/$1"
      else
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
