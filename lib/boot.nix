{
  id,
  version,
  sizes,
  swapGiB,
}:
{
  config,
  lib,
  pkgs,
  ...
}:
let
  # Nixpkgs signs modules with deterministic per-module certificates.
  kernelImage = config.boot.kernelPackages.rebuildImage {
    inherit (config.system) modulesTree;
  };
in
{
  imports = [
    ./init.nix
    ./dbus.nix
    ./verity.nix
    (import ./updates.nix { inherit id sizes; })
    (import ./state.nix { inherit id sizes swapGiB; })
  ];
  system = {
    image = { inherit id version; };
    nixos.extraOSReleaseArgs.DEFAULT_HOSTNAME = lib.mkDefault "${id}-??????";
    activatable = false;
    switch.enable = false;
  };
  nix.enable = false;
  networking.hostName = lib.mkDefault "";
  services.resolved.enable = lib.mkDefault true;
  documentation.nixos.enable = false;
  # Firmware trusts our db key directly, including for capsule updates.
  services.fwupd.uefiCapsuleSettings = lib.mkIf config.services.fwupd.enable {
    DisableShimForSecureBoot = true;
  };
  boot.initrd.systemd.tmpfiles.settings.image = lib.mkIf config.services.fwupd.enable {
    "/run/fwupd-efi/fwupdx64.efi.signed".C.argument = "/fwupdx64.efi.signed";
  };
  environment.profiles = lib.mkForce [ "/usr" ];
  environment.variables.NIXPKGS_CONFIG = lib.mkForce null;
  environment.sessionVariables.XDG_DATA_DIRS = lib.optionals config.services.flatpak.enable [
    "$HOME/.local/share/flatpak/exports/share"
    "/var/lib/flatpak/exports/share"
  ];
  environment.binsh = lib.mkForce null;
  environment.usrbinenv = null;
  boot.loader.grub.enable = false;
  boot.kernelPackages = lib.mkDefault pkgs.linuxPackages_latest;
  boot.uki.settings.UKI.Linux = "${kernelImage}/${config.system.boot.loader.kernelFile}";
  boot.initrd.supportedFilesystems = [
    "btrfs"
    "erofs"
  ];
  boot.initrd.availableKernelModules = [ "dm_crypt" ];
  boot.kernelParams = [
    "rootflags=nodev,nosuid,noexec"
    "systemd.image_policy=esp=unprotected:usr=signed:var=encrypted+absent:swap=encrypted+absent+unused:home=unprotected+absent:=ignore"
    "systemd.image_filter=usr=${id}_${version}:usr-verity=${id}_${version}_verity:usr-verity-sig=${id}_${version}_verity_sig:var=${id}-var:home=${id}-home:swap=${id}-swap"
  ];
}
