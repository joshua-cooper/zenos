{ pkgs, ... }:
let
  # CVE-2024-23342 affects software private-key operations. The age
  # plugin delegates ECDH to the Trezor. Keep the exception local.
  packages = import pkgs.path {
    inherit (pkgs.stdenv.hostPlatform) system;
    config.permittedInsecurePackages = [ "python3.14-ecdsa-0.19.2" ];
  };
  agent = packages.trezor-agent.override {
    libagent =
      (packages.python3Packages.libagent.override {
        pinentry-curses = pkgs.pinentry-gnome3;
      }).overrideAttrs
        (old: {
          patches = (old.patches or [ ]) ++ [ ./trezor-pairing.patch ];
        });
  };
in
{
  environment.systemPackages = [
    pkgs.age
    pkgs.gitMinimal
    (pkgs.passage.override { git = pkgs.gitMinimal; })
    (pkgs.linkFarm "age-plugin-trezor" {
      "bin/age-plugin-trezor" = "${agent}/bin/age-plugin-trezor";
    })
  ];

  # Grant the active seat access to Trezor Core in normal USB mode.
  services.udev.packages = [
    (pkgs.writeTextDir "lib/udev/rules.d/70-trezor.rules" ''
      SUBSYSTEM=="usb", ENV{DEVTYPE}=="usb_device", ATTR{idVendor}=="1209", ATTR{idProduct}=="53c1", TAG+="uaccess"
    '')
  ];
}
