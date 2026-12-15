{ pkgs, ... }:
{
  # Require DMA translation and synchronous invalidation on Intel.
  boot.kernelParams = [
    "intel_iommu=on"
    "iommu.strict=1"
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
  };
  services = {
    fwupd.enable = true;
    hardware.bolt.enable = true;
    # GDM has its own fingerprint stack. Keep administrative prompts
    # separate from the sensor used to unlock an active session.
    fprintd = {
      enable = true;
      enablePam = false;
    };
    power-profiles-daemon.enable = true;
  };
}
