{ pkgs, ... }:
{
  boot.kernelParams = [
    "quiet"
    # Stop DMA through PCI bridges during the handoff to the IOMMU.
    "efi=disable_early_pci_dma"
    "intel_iommu=on"
    "iommu.strict=1"
    # The keyboard uses i8042. Authorize only hardwired USB ports
    # until USBGuard takes over. The installer needs external storage.
    "usbcore.authorized_default=2"
  ];
  boot.initrd.availableKernelModules = [
    "nvme"
    "xhci_pci"
    "usbhid"
    "thunderbolt"
  ];
  hardware = {
    enableRedistributableFirmware = true;
    cpu.intel.updateMicrocode = true;
    graphics.extraPackages = [ pkgs.intel-media-driver ];
    bluetooth.enable = true;
    sensor.iio.enable = true;
  };
  # Limit fingerprint authentication to polkit and GDM's dedicated stack.
  security.pam.services.polkit-1.fprintAuth = true;
  services = {
    fwupd.enable = true;
    hardware.bolt.enable = true;
    fprintd = {
      enable = true;
      enablePam = false;
    };
    power-profiles-daemon.enable = true;
  };
}
