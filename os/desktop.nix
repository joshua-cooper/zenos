{ pkgs, ... }:
{
  system.stateVersion = "26.11";
  networking.networkmanager.enable = true;
  services = {
    desktopManager.gnome.enable = true;
    displayManager.gdm.enable = true;
    gnome = {
      core-apps.enable = false;
      gnome-initial-setup.enable = false;
      gnome-software.enable = true;
    };
    flatpak.enable = true;
    homed = {
      enable = true;
      settings.Home = {
        DefaultStorage = "luks";
        DefaultFileSystemType = "btrfs";
      };
    };
    pipewire = {
      enable = true;
      pulse.enable = true;
      alsa.enable = true;
    };
  };
  security.rtkit.enable = true;
  environment.gnome.excludePackages = with pkgs; [
    gnome-tour
    gnome-user-docs
    gnome-extensions-app
  ];
  environment.systemPackages = with pkgs; [
    nautilus
    ptyxis
  ];
}
