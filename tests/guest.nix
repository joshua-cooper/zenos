{
  system.stateVersion = "26.11";
  boot.initrd.availableKernelModules = [
    "virtio_pci"
    "virtio_blk"
  ];
  boot.kernelParams = [ "console=ttyS0" "systemd.journald.forward_to_console=yes" ];
}
