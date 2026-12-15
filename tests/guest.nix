{ ... }:
{
  imports = [ ./probe.nix ];
  system.stateVersion = "26.11";
  boot.initrd.availableKernelModules = [
    "virtio_pci"
    "virtio_blk"
  ];
  boot.initrd.systemd.services."systemd-veritysetup@usr".unitConfig.FailureAction = "poweroff-force";
  boot.initrd.systemd.services.image-policy.unitConfig.FailureAction = "poweroff-force";
  boot.initrd.systemd.services."systemd-cryptsetup@var".unitConfig.FailureAction = "poweroff-force";
  boot.initrd.luks.devices.var.crypttabExtraOpts = [ "headless" ];
  boot.supportedFilesystems = [ "ext4" ];
  networking.useDHCP = false;
  boot.kernelParams = [
    "systemd.firstboot=no"
    "console=ttyS0"
    "systemd.journald.forward_to_console=yes"
  ];
}
