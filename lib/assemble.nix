{
  pkgs,
  release,
  layout,
  swapGiB,
}:
let
  stage = import ./stage.nix {
    inherit pkgs;
    inherit (layout) sizes;
  };
  runtimeInputs =
    with pkgs;
    stage.inputs
    ++ [
      systemd
      dosfstools
      mtools
    ];
  runtimeEnv = {
    inherit release;
    layout = layout.disk;
  };
  prepare =
    stage.script
    + builtins.readFile ./write-image.sh
    + ''
      prepare_release() {
          if (( $# == 4 )) && ! [[ $4 =~ ^[1-9][0-9]{0,4}$ ]]; then
              echo "Expected a swap size in GiB from 1 to 99999" >&2
              exit 1
          fi
          work=$(mktemp -d)
          trap 'rm -rf "$work"' EXIT
          read_manifest "$1" "$2" "$work/release"
          stage_files
          cd "$work"
          copy_efi release esp
          mkdir esp/loader
          echo 'editor no' > esp/loader/loader.conf
          if (( $# == 4 )); then echo "$4" > esp/loader/swap-gib; fi
      }
    '';
in
{
  assemble = pkgs.writeShellApplication {
    name = "assemble";
    inherit runtimeInputs runtimeEnv;
    text = prepare + ''
      if (( $# < 3 || $# > 4 )); then
          echo "Usage: assemble CERT RELEASE NEW-IMAGE [SWAP-GIB]" >&2
          exit 1
      fi
      image=$(new_image "$3")
      prepare_release "$@"
      write_image release --empty=create --size=auto "$image"
    '';
  };
  install = pkgs.writeShellApplication {
    name = "install-image";
    runtimeInputs =
      runtimeInputs
      ++ (with pkgs; [
        cryptsetup
        diffutils
        jq
        util-linux
      ]);
    runtimeEnv = runtimeEnv // {
      minimumMiB = layout.sizes.minimum;
    };
    text =
      prepare
      + builtins.readFile ./target.sh
      + ''
        if (( EUID || $# < 3 || $# > 4 )); then
            echo "Run as root: install-image CERT RELEASE WHOLE-DISK [SWAP-GIB]" >&2
            exit 1
        fi
        select_disk "$3"
        prepare_release "$@"
        confirm_install "''${4-${toString swapGiB}}"
        write_image release --empty=force "$disk"
        verify_install esp usr-x86-64-verity-sig.raw
      '';
  };
}
