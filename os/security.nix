{
  # A dump can outlive an unlocked home. Even a journal-only crash
  # report can include the process environment. Disable both handlers.
  systemd.coredump.enable = false;
  boot.kernel.sysctl = {
    "kernel.core_pattern" = "";
    "kernel.core_uses_pid" = 0;
  };
}
