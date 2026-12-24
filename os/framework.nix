{ config, pkgs, ... }:
let
  quitSplash = "-${config.boot.plymouth.package}/bin/plymouth quit";
in
{
  environment.etc.machine-info.text = ''
    PRETTY_HOSTNAME="Framework 13 Pro"
  '';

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
  boot.plymouth = {
    enable = true;
    theme = "bgrt";
    # Use the firmware framebuffer until the xe driver loads after switch-root.
    extraConfig = "UseSimpledrm=1";
    # Keep the firmware logo without the NixOS watermark.
    logo = pkgs.runCommand "transparent.png" { } ''
      ${pkgs.imagemagick}/bin/magick -size 1x1 xc:none png:"$out"
    '';
  };
  # Both first-boot wizards need the text console.
  boot.initrd.systemd.services.systemd-cryptenroll-firstboot.serviceConfig.ExecStartPre = quitSplash;
  systemd.services.systemd-homed-firstboot.serviceConfig.ExecStartPre = quitSplash;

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
