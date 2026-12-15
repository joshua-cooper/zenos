{
  pkgs,
  release,
  slotGiB,
}:
let
  inherit (pkgs) lib;
  ini = pkgs.formats.ini { };
  # All capacities here are in MiB. Root must fit one staged release,
  # including its tree, with room for the UKI, LUKS and filesystem metadata.
  sizes = rec {
    esp = 1024;
    usr = slotGiB * 1024;
    verity = slotGiB * 16;
    root = usr + verity + 2048;
    home = 1024;
    # Leave 4 MiB for the signature slots, alignment and both GPTs.
    minimum = esp + 2 * (usr + verity) + root + home + 4;
  };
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
        "10-esp.conf" = partition (if compact then "260M" else "${toString sizes.esp}M") {
          Type = "esp";
          Format = "vfat";
          CopyFiles = "/esp:/";
        };
      }
      // slot "0" "usr-x86-64" "" "${toString sizes.usr}M"
      // slot "1" "usr-x86-64-verity" "_verity" "${toString sizes.verity}M"
      // slot "2" "usr-x86-64-verity-sig" "_verity_sig" "16K"
    );
in
{
  inherit sizes;
  disk = layout { };
  usb = layout { compact = true; };
  target = layout { fromUSB = true; };
}
