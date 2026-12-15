{
  pkgs,
  release,
  layout,
}:
pkgs.writeShellApplication {
  name = "assemble";
  runtimeInputs = with pkgs; [
    (import ./stage.nix {
      inherit pkgs;
      inherit (layout) sizes;
    })
    systemd
    coreutils
    dosfstools
    mtools
  ];
  runtimeEnv = {
    inherit release;
    layout = layout.disk;
  };
  text = builtins.readFile ./write-image.sh + ''
    if (( $# < 3 || $# > 4 )); then
        echo "Usage: assemble CERT RELEASE NEW-IMAGE [SWAP-GIB]" >&2
        exit 1
    fi
    if (( $# == 4 )) && ! [[ $4 =~ ^[1-9][0-9]{0,4}$ ]]; then
        echo "Expected a swap size in GiB from 1 to 99999" >&2
        exit 1
    fi
    image=$(new_image "$3")
    work=$(mktemp -d)
    trap 'rm -rf "$work"' EXIT
    stage-release "$1" "$2" "$work/release"
    cd "$work"

    mkdir -p esp/EFI/{BOOT,Linux,systemd} esp/loader
    echo 'editor no' > esp/loader/loader.conf
    if (( $# == 4 )); then echo "$4" > esp/loader/swap-gib; fi
    cp release/BOOTX64.EFI esp/EFI/systemd/systemd-bootx64.efi
    mv release/BOOTX64.EFI esp/EFI/BOOT/
    mv "release/$release.efi" esp/EFI/Linux/
    write_image release "$image"
  '';
}
