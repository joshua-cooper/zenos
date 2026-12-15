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
  bind = source: target: options: mount: {
    what = "/sysroot${source}";
    where = "/sysroot${target}";
    type = "none";
    inherit options;
    requiredBy = [ "initrd-fs.target" ];
    before = [ "initrd-fs.target" ];
    requires = [ mount ];
    after = [ mount ];
    unitConfig.DefaultDependencies = false;
  };
in
{
  imports = [
    ./verity.nix
    (import ./updates.nix { inherit id slotGiB; })
    (import ./state.nix { inherit id swapGiB; })
  ];
  system = {
    image = { inherit id version; };
    nixos.extraOSReleaseArgs.DEFAULT_HOSTNAME = lib.mkDefault "${id}-??????";
    nixos-init.enable = true;
    etc.overlay = {
      enable = true;
      mutable = false;
    };
    activatable = false;
    switch.enable = false;
  };
  systemd.sysusers.enable = true;
  nix.enable = false;
  networking.hostName = lib.mkDefault "";
  services.resolved.enable = lib.mkDefault true;
  documentation.nixos.enable = false;
  environment.binsh = lib.mkForce null;
  environment.usrbinenv = null;
  # nspawn opens this lock with O_NOFOLLOW. Bind sysusers' lock file.
  environment.etc.".pwd.lock" = {
    text = "";
    mode = "0600";
  };
  # The upstream rules also try to create directories in read-only /etc.
  environment.etc."tmpfiles.d/credstore.conf".text = ''
    z /run/credstore 0700 root root
    z /run/credstore.encrypted 0700 root root
  '';
  boot.loader.grub.enable = false;
  # /nix itself is read-only. Rebinding its store subdirectory in
  # nixos-init would propagate a second mount into /usr/nix.
  boot.nixStoreMountOpts = [ ];
  boot.initrd.systemd = {
    root = null;
    mounts = [
      (bind "/usr/nix" "/nix" "bind,ro,nodev,nosuid" "sysroot-usr.mount")
      (bind "/var/lib/nixos/machine-id" "/etc/machine-id" "bind" "sysroot-etc.mount")
      (bind "/var/lib/nixos/etc/.pwd.lock" "/etc/.pwd.lock" "bind" "sysroot-etc.mount")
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
  ];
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
