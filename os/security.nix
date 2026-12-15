{ lib, ... }:
{
  security = {
    sudo.enable = false;
    run0.enable = true;
    # The default polkit action lets a subsequent transient unit reuse
    # an earlier GNOME authorization, even for a different command.
    polkit.extraConfig = ''
      polkit.addRule(function(action) {
        if (action.id == "org.freedesktop.systemd1.manage-units")
          return polkit.Result.AUTH_ADMIN;
      });
    '';

    # homed manages accounts, UDisks handles removable media and
    # nsresourced allocates container IDs. None needs these wrappers.
    wrappers =
      lib.genAttrs
        [
          "chsh"
          "mount"
          "newgidmap"
          "newgrp"
          "newuidmap"
          "passwd"
          "sg"
          "su"
          "umount"
        ]
        (_: {
          enable = false;
        });
  };

  # A dump can outlive an unlocked home. Even a journal-only crash
  # report can include the process environment. Disable both handlers.
  systemd.coredump.enable = false;
  boot.kernel.sysctl = {
    "kernel.core_pattern" = "";
    "kernel.core_uses_pid" = 0;
  };
}
