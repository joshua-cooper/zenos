{ pkgs, ... }:
{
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
    fprintd.enable = true;
    power-profiles-daemon.enable = true;
  };
}
