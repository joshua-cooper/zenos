{
  id,
  version,
  slotGiB,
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
    (import ./updates.nix { inherit id slotGiB; })
    (import ./state.nix { inherit id swapGiB; })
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
    "systemd.machine_id=firmware"
    "module.sig_enforce=1"
    "lockdown=integrity"
    "root=dissect"
    "rootflags=nodev,nosuid"
    "mount.usr=dissect"
    "mount.usrflags=ro,nodev,nosuid"
    "rw"
    "systemd.image_policy=esp=unprotected:usr=signed:root=encrypted+absent:swap=encrypted+absent+unused:home=unprotected+absent:=ignore"
    "systemd.image_filter=usr=${id}_${version}:usr-verity=${id}_${version}_verity:usr-verity-sig=${id}_${version}_verity_sig:root=${id}-root:home=${id}-home:swap=${id}-swap"
  ];
}
