{
  config,
  lib,
  pkgs,
  ...
}:
let
  # Changing the word list would rename machines on update.
  worlds = pkgs.fetchurl {
    url = "https://raw.githubusercontent.com/systemd/systemd/v262.2/hostname-wordlist/worlds";
    hash = "sha256-J91HsJ7LhELSYYwBA91u7osSdD0N2TFEjeDW6in4wIM=";
  };
in
{
  system.stateVersion = "26.11";
  system.nixos = {
    distroId = "zenos";
    distroName = "ZenOS";
    extraOSReleaseArgs.DEFAULT_HOSTNAME = "zenos-$-????";
  };
  boot.initrd.systemd.contents."/etc/systemd/hostname-wordlist/1".source = worlds;
  environment.etc."systemd/hostname-wordlist/1".source = worlds;
  # Keep inactive OS partitions out of Files and the portal file chooser.
  services.udev.extraRules = ''
    ENV{ID_DISSECT_IMAGE}!="", ENV{ID_PART_ENTRY_NAME}=="_empty|${config.system.image.id}_*", ENV{UDISKS_IGNORE}="1"
  '';
  i18n = {
    extraLocales = "all";
    inputMethod.ibus.engines = with pkgs.ibus-engines; [
      bamboo
      chewing
      hangul
      libpinyin
      m17n
      mozc
    ];
  };
  fonts.packages = [ pkgs.noto-fonts ];
  networking.networkmanager = {
    enable = true;
    settings.keyfile.path = "/var/lib/NetworkManager/system-connections";
    wifi.backend = "iwd";
  };
  services = {
    # userdb classifies GDM's reserved greeter IDs as dynamic. Keep
    # NixOS's warning for any other system users in the regular range.
    userdbd.silenceHighSystemUsers = lib.all (
      u:
      !u.isSystemUser
      || u.uid == null
      || u.uid < 1000
      || u.uid == 65534
      || (u.uid >= 60578 && u.uid <= 60705)
    ) (lib.attrValues config.users.users);
    desktopManager.gnome = {
      enable = true;
      favoriteAppsOverride = ''
        [org.gnome.shell]
        favorite-apps=['org.gnome.Nautilus.desktop', 'org.gnome.Software.desktop', 'org.gnome.Ptyxis.desktop']
      '';
    };
    displayManager.gdm.enable = true;
    gnome = {
      core-apps.enable = false;
      gnome-browser-connector.enable = false;
      gnome-initial-setup.enable = false;
      gnome-remote-desktop.enable = false;
      gnome-software.enable = true;
      gnome-user-share.enable = false;
      rygel.enable = false;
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
  # Resolve multicast names without advertising the laptop.
  services.avahi.enable = false;
  services.resolved.settings.Resolve = {
    MulticastDNS = "resolve";
    LLMNR = false;
  };
  # The rules are already part of the immutable image.
  environment.etc."tmpfiles.d/polkit-tmpfiles.conf".source = "/dev/null";
  # colord would normally create this directory on startup.
  environment.etc.colord.source = pkgs.emptyDirectory;
  systemd.services.colord.serviceConfig.ConfigurationDirectoryMode = "0555";
  # timedated replaces a symlink atomically when GNOME changes time zone.
  environment.etc.localtime = {
    source = "/var/lib/systemd/timedate/localtime";
    mode = "direct-symlink";
  };
  systemd.tmpfiles.settings.timedate."/var/lib/systemd/timedate/localtime".L.argument =
    "/etc/zoneinfo/UTC";
  systemd.services.systemd-timedated = {
    environment.SYSTEMD_ETC_LOCALTIME = "/var/lib/systemd/timedate/localtime";
    serviceConfig.StateDirectory = "systemd/timedate";
  };
  # Only the user created by the console wizard administers this laptop.
  systemd.services.systemd-homed-firstboot = {
    overrideStrategy = "asDropin";
    # An interrupted setup should prompt again. Check the records on
    # encrypted /var, since the home partition may be unavailable.
    unitConfig = {
      ConditionFirstBoot = "";
      ConditionPathExistsGlob = "!/var/lib/systemd/home/*.identity";
    };
    serviceConfig.ImportCredential = "";
    serviceConfig.ExecStart = [
      ""
      (lib.concatStringsSep " " [
        "${config.systemd.package}/bin/homectl firstboot"
        "--prompt-new-user --member-of=wheel --prompt-groups=no --prompt-shell=no --mute-console=yes"
        # Keep room for metadata when homed reactivates an image.
        # Sizing is per machine. Disable rebalancing across boards too.
        "--disk-size=90%% --rebalance-weight=off --auto-resize-mode=off --luks-offline-discard=no"
      ])
    ];
  };
  environment.etc."flatpak/remotes.d/flathub.flatpakrepo".source = pkgs.fetchurl {
    url = "https://dl.flathub.org/repo/flathub.flatpakrepo";
    hash = "sha256-M3HdJQ5h2eFjNjAHP+/aFTzUQm9y9K+gwzc64uj+oDo=";
  };
  programs.bash.vteIntegration = true;
  environment.gnome.excludePackages = with pkgs; [
    gnome-tour
    gnome-user-docs
    gnome-extensions-app
  ];
  # Native portal file chooser and host terminal. Install other apps in Software.
  environment.systemPackages = with pkgs; [
    nautilus
    ptyxis
  ];
}
