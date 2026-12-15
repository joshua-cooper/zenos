{ pkgs }:
pkgs.runCommand "check-usr"
  {
    nativeBuildInputs = with pkgs; [
      python3
      erofs-utils
    ];
  }
  ''
    set -o pipefail
    mkdir tree
    printf '%s\n' "$PWD/tree" > paths
    echo '{}' > layout
    echo example > tree/a
    cp tree/a tree/b
    build() {
      python3 ${../lib/usr.py} paths layout |
        env -u SOURCE_DATE_EPOCH mkfs.erofs --tar=f --all-root -T 1 -U 00000000-0000-0000-0000-000000000000 "$1"
    }

    # A copied, optimised store must yield the same filesystem.
    build original
    ln -f tree/a tree/b
    chmod a-w tree tree/a
    build optimised
    cmp original optimised

    # Changing the executable bit must still change the image.
    chmod u+x tree/a
    build executable
    if cmp -s original executable; then exit 1; fi
    touch "$out"
  ''
