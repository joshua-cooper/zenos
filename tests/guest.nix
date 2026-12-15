{ ... }:
{
  imports = [ ./probe.nix ];
  system.stateVersion = "26.11";
  boot.initrd.availableKernelModules = [
    "virtio_pci"
    "virtio_blk"
  ];
  networking.useDHCP = false;
  boot.kernelParams = [
    "console=ttyS0"
    "systemd.journald.forward_to_console=yes"
  ];
}
