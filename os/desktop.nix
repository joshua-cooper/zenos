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
  imports = [
    ./languages.nix
    ./network.nix
  ];
  # Remote Login asks systemd to enable a system unit. Keep that opt-in
  # under /run for this boot. Desktop Sharing uses the user's own config.
  nixpkgs.overlays = [
    (_: prev: {
      gnome-remote-desktop = prev.gnome-remote-desktop.overrideAttrs (old: {
        postPatch = (old.postPatch or "") + ''
          # The first boolean after the unit list is systemd's runtime flag.
          file=src/grd-enable-service.c
          sed -i '/{ unit, NULL },$/ { n; s/FALSE/bus_type == G_BUS_TYPE_SYSTEM/; }' "$file"
          test "$(grep -c 'bus_type == G_BUS_TYPE_SYSTEM' "$file")" = 2
        '';
        # Settings writes the system user's local state under /var.
        postInstall = (old.postInstall or "") + ''
          sed -i '\|^d /etc/gnome-remote-desktop |d' "$out/lib/tmpfiles.d/gnome-remote-desktop-tmpfiles.conf"
        '';
      });
    })
  ];
  # The configuration daemon invokes pkexec by name.
  systemd.services.gnome-remote-desktop-configuration = {
    overrideStrategy = "asDropin";
    environment.PATH = lib.mkForce "${config.security.wrapperDir}:/usr/bin";
  };

  system.stateVersion = "26.11";
  system.nixos = {
    distroId = "zenos";
    distroName = "ZenOS";
    extraOSReleaseArgs.DEFAULT_HOSTNAME = "zenos-$-????";
  };
  boot.initrd.systemd.contents."/etc/systemd/hostname-wordlist/1".source = worlds;
  environment.etc."systemd/hostname-wordlist/1".source = worlds;
  # graphical.target only waits for the display manager. Let the greeter's
  # GNOME Shell report readiness before accepting a new OS release.
  systemd.services.gdm-ready = {
    description = "Check the GNOME login screen";
    after = [ "display-manager.service" ];
    before = [ "systemd-boot-check-no-failures.service" ];
    requiredBy = [ "boot-complete.target" ];
    # Query the existing user manager. --machine would create a login
    # session with every attempt, even on a machine without a display.
    environment.XDG_RUNTIME_DIR = "/run/user/${toString config.users.users.gdm-greeter.uid}";
    serviceConfig = {
      Type = "oneshot";
      User = "gdm-greeter";
      TimeoutStartSec = "60s";
    };
    script = ''
      until [[ -S $XDG_RUNTIME_DIR/bus ]] && systemctl --user --quiet is-active org.gnome.Shell@gdm.service; do
        sleep 0.5
      done
    '';
  };
  # Keep inactive OS partitions out of Files and the portal file chooser.
  services.udev.extraRules = ''
    ENV{ID_DISSECT_IMAGE}!="", ENV{ID_PART_ENTRY_NAME}=="_empty|${config.system.image.id}_*", ENV{UDISKS_IGNORE}="1"
  '';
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
        favorite-apps=['org.gnome.Nautilus.desktop', 'org.gnome.Console.desktop']
      '';
    };
    displayManager.gdm.enable = true;
    gnome = {
      core-apps.enable = false;
      gnome-browser-connector.enable = false;
      gnome-initial-setup.enable = false;
      gnome-remote-desktop.enable = true;
      gnome-software.enable = true;
      gnome-user-share.enable = false;
      rygel.enable = false;
      sushi.enable = true;
    };
    flatpak.enable = true;
    printing = {
      enable = true;
      # OpenPrinting/cups#1751 (67dcee9f and e11ff1a9), fixed in 2.4.21.
      # Parse the device URI instead of the end of the printer name.
      package =
        assert lib.assertMsg (
          pkgs.cups.version == "2.4.20"
        ) "CUPS changed. Remove the temporary queue backport for OpenPrinting/cups#1751.";
        pkgs.cups.overrideAttrs (old: {
          postPatch = (old.postPatch or "") + ''
            substituteInPlace scheduler/ipp.c \
              --replace-fail 'httpSeparateURI(HTTP_URI_CODING_ALL, ptr,' 'httpSeparateURI(HTTP_URI_CODING_ALL, device_uri_ptr,' \
              --replace-fail 'cupsdSetDeviceURI(printer, ptr);' 'cupsdSetDeviceURI(printer, device_uri_ptr);'
          '';
        });
      webInterface = false;
      # Keep the scheduler private even from containers sharing host networking.
      listenAddresses = [ ];
      # CUPS can use temporary DNS-SD queues directly.
      browsed.enable = false;
    };
    ipp-usb.enable = true;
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
  # Default to manual brightness in the greeter and desktop sessions.
  programs.dconf.profiles = lib.genAttrs [ "gdm" "user" ] (profile: {
    databases = [
      { settings."org/gnome/settings-daemon/plugins/power".ambient-enabled = false; }
    ]
    ++ lib.optionals (profile == "gdm") [
      { settings."org/gnome/login-screen".logo = ""; }
    ];
  });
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
  systemd.services.systemd-homed-firstboot.serviceConfig.ExecStart = [
    ""
    (lib.concatStringsSep " " [
      "${config.systemd.package}/bin/homectl firstboot"
      "--prompt-new-user --member-of=wheel --prompt-groups=no --prompt-shell=no --mute-console=yes"
      # Keep room for metadata when homed reactivates an image.
      # Sizing is per machine. Disable rebalancing across boards too.
      "--disk-size=90%% --rebalance-weight=off --auto-resize-mode=off --luks-offline-discard=no"
    ])
  ];
  environment.etc."flatpak/remotes.d/flathub.flatpakrepo".source = pkgs.fetchurl {
    url = "https://dl.flathub.org/repo/flathub.flatpakrepo";
    hash = "sha256-M3HdJQ5h2eFjNjAHP+/aFTzUQm9y9K+gwzc64uj+oDo=";
  };
  # The Manage Printing launcher opens the disabled CUPS web interface.
  environment.extraSetup = "rm -f $out/share/applications/cups.desktop";
  # Avoid pulling in scanner drivers through ipp-usb.
  hardware.sane.enable = false;
  programs.gnome-disks.enable = true;
  programs.bash.vteIntegration = true;
  programs.ssh = {
    enableAskPassword = true;
    askPassword = toString (
      pkgs.writeShellScript "ssh-askpass" ''
        export GI_TYPELIB_PATH=${
          lib.makeSearchPath "lib/girepository-1.0" [
            pkgs.gcr_4
            pkgs.libnotify
            pkgs.gdk-pixbuf
          ]
        }
        exec ${pkgs.gjs}/bin/gjs -m ${./ssh-askpass.js} "$@"
      ''
    );
  };
  # Let the socket start GCR after GNOME exports the display. Its child
  # ssh-agent needs a graphical prompt for FIDO PINs.
  systemd.user.services.gcr-ssh-agent = {
    wantedBy = lib.mkForce [ ];
    environment.SSH_ASKPASS = config.programs.ssh.askPassword;
  };
  environment.gnome.excludePackages = with pkgs; [
    gnome-tour
    gnome-extensions-app
  ];
  # Keep Files, its preview service, desktop help and the terminal native.
  environment.systemPackages = with pkgs; [
    nautilus
    gnome-console
    restic
    wl-clipboard
    yelp
    # Register only the thumbnailer from Papers, already pulled in by Sushi.
    (pkgs.linkFarm "papers-thumbnailer" {
      "share/thumbnailers/papers.thumbnailer" = "${papers}/share/thumbnailers/papers.thumbnailer";
    })
  ];
}
