{
  # GNOME controls newly attached devices when a local session locks.
  services.usbguard = {
    enable = true;
    dbus.enable = true;
    presentDevicePolicy = "keep";
    insertedDevicePolicy = "block";
    rules = ''
      allow id *:* label "GNOME_SETTINGS_DAEMON_RULE"
    '';
  };
  # GDM is an active session but no user has authenticated yet.
  programs.dconf.profiles.gdm.databases = [
    { settings."org/gnome/desktop/privacy".usb-protection-level = "always"; }
  ];
  security.polkit.extraConfig = ''
    polkit.addRule(function(action, subject) {
      if (subject.active && subject.local &&
          (action.id == "org.usbguard1.setParameter" ||
           action.id == "org.usbguard.Devices1.applyDevicePolicy"))
        return polkit.Result.YES;
    });
  '';
}
