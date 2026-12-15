{ pkgs }:
let
  package = pkgs.runCommand "usr-fixture" { } ''
    mkdir -p "$out/bin"
    echo demo > "$out/program"
    chmod +x "$out/program"
    ln -s "$out/program" "$out/bin/demo"
    ln -s demo "$out/bin/alias"
    echo value > "$out/config"
  '';
  layout = pkgs.writeText "usr.json" (
    builtins.toJSON {
      bin.source = "${package}/bin";
      "etc/default".source = "${package}/config";
      "etc/restricted" = {
        source = "${package}/config";
        mode = "0440";
      };
      "etc/state" = {
        source = "/var/lib/state";
        mode = "direct-symlink";
      };
    }
  );
in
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
    printf '%s\n' "$PWD/tree" ${package} > paths
    echo example > tree/a
    cp tree/a tree/b
    build() {
      python3 ${../lib/usr.py} paths ${layout} |
        env -u SOURCE_DATE_EPOCH mkfs.erofs --tar=f --all-root -T 1 -U 00000000-0000-0000-0000-000000000000 "$1"
    }

    # A copied, optimised store must yield the same filesystem.
    build original
    ln -f tree/a tree/b
    chmod a-w tree tree/a
    build optimised
    cmp original optimised

    # Store links become real files. Aliases and state links keep their meaning.
    fsck.erofs --extract=usr --no-preserve-owner --preserve-perms original
    test -x usr/bin/demo
    test ! -L usr/bin/demo
    test usr/bin/demo -ef usr${package}/program
    test "$(readlink usr/bin/alias)" = demo
    test usr/etc/default -ef usr${package}/config
    test "$(stat -c %a usr/etc/default)" = 444
    test "$(stat -c %a usr/etc/restricted)" = 440
    cmp usr/etc/restricted usr/etc/default
    test "$(readlink usr/etc/state)" = /var/lib/state

    # Changing the executable bit must still change the image.
    chmod u+x tree/a
    build executable
    if cmp -s original executable; then exit 1; fi
    touch "$out"
  ''
