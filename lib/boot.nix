{
  id,
  version,
  swapGiB,
}:
{ config, lib, pkgs, ... }:
let
  # Nixpkgs signs modules with deterministic per-module certificates.
  kernelImage = config.boot.kernelPackages.rebuildImage {
    inherit (config.system) modulesTree;
  };
in
{
  imports = [
    ./verity.nix
    (import ./updates.nix { inherit id; })
    (import ./state.nix { inherit id swapGiB; })
  ];
  system = {
    image = { inherit id version; };
    nixos.extraOSReleaseArgs.DEFAULT_HOSTNAME = lib.mkDefault "${id}-??????";
    nixos-init.enable = true;
    etc.overlay.enable = true;
    activatable = false;
    switch.enable = false;
  };
  systemd.sysusers.enable = true;
  nix.enable = false;
  networking.hostName = lib.mkDefault "";
  documentation.nixos.enable = false;
  environment.usrbinenv = null;
  boot.loader.grub.enable = false;
  boot.initrd.systemd = {
    root = null;
    mounts = [
      {
        what = "/sysroot/usr/nix";
        where = "/sysroot/nix";
        type = "none";
        options = "bind,ro";
        requiredBy = [ "initrd-fs.target" ];
        before = [ "initrd-fs.target" ];
        requires = [ "sysroot-usr.mount" ];
        after = [ "sysroot-usr.mount" ];
        unitConfig.DefaultDependencies = false;
      }
    ];
  };
  boot.kernelPackages = pkgs.linuxPackages_latest;
  boot.uki.settings.UKI.Linux = "${kernelImage}/${config.system.boot.loader.kernelFile}";
  boot.initrd.supportedFilesystems = [
    "btrfs"
    "erofs"
  ];
  boot.initrd.availableKernelModules = [
    "dm_verity"
    "dm_crypt"
    "tpm_crb"
  ];
  boot.kernelParams = [
    "systemd.machine_id=firmware"
    "module.sig_enforce=1"
    "lockdown=integrity"
    "root=dissect"
    "mount.usr=dissect"
    "rw"
    "systemd.image_policy=esp=unprotected:usr=signed:root=encrypted+absent:swap=encrypted+absent+unused:home=unprotected+absent:=ignore"
    "systemd.image_filter=usr=${id}_${version}:usr-verity=${id}_${version}_verity:usr-verity-sig=${id}_${version}_verity_sig:root=${id}-root:home=${id}-home:swap=${id}-swap"
  ];
}
