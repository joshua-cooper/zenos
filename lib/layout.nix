{
  pkgs,
  release,
  slotGiB,
}:
let
  inherit (pkgs) lib;
  ini = pkgs.formats.ini { };
  partition =
    size: fields:
    ini.generate "partition.conf" {
      Partition =
        fields
        // lib.optionalAttrs (size != null) {
          SizeMinBytes = size;
          SizeMaxBytes = size;
        };
    };

  # The USB carries only the occupied slot. On the installed disk both
  # slots have identical capacity, independent of the first release size.
  layout =
    {
      compact ? false,
      fromUSB ? false,
    }:
    let
      slot =
        order: type: suffix: size:
        let
          signature = type == "usr-x86-64-verity-sig";
          activeSize = if compact && !signature then null else size;
          empty = {
            Type = type;
            Label = "_empty";
          };
        in
        {
          "2${order}-${type}.conf" = partition activeSize {
            Type = type;
            Label = "${release}${suffix}";
            ReadOnly = true;
            CopyBlocks = if fromUSB then "auto" else "/${type}.raw";
          };
        }
        // lib.optionalAttrs (!compact) {
          "3${order}-${type}.conf" = partition size (
            empty // lib.optionalAttrs (!signature) { NoAuto = true; }
          );
        };
    in
    pkgs.linkFarm "install.d" (
      {
        "10-esp.conf" = partition (if compact then "256M" else "1G") {
          Type = "esp";
          Format = "vfat";
          CopyFiles = "/esp:/";
        };
      }
      // slot "0" "usr-x86-64" "" "${toString slotGiB}G"
      // slot "1" "usr-x86-64-verity" "_verity" "${toString (slotGiB * 16)}M"
      // slot "2" "usr-x86-64-verity-sig" "_verity_sig" "16K"
    );
in
{
  # ESP and two data/hash slots, plus 4 MiB for both signatures and GPT.
  systemBytes = (1024 + 2 * slotGiB * (1024 + 16) + 4) * 1024 * 1024;
  disk = layout { };
  usb = layout { compact = true; };
  target = layout { fromUSB = true; };
}
