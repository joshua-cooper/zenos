{ config, ... }:
{
  # The kernel-specific build includes the BPF programs for managed user
  # namespaces and mounting layered OCI images in them.
  systemd.package = config.boot.kernelPackages.systemd;
  systemd.additionalUpstreamSystemUnits = [
    "systemd-nsresourced.service"
    "systemd-nsresourced.socket"
    "systemd-mountfsd.service"
    "systemd-mountfsd.socket"
  ];
  systemd.sockets.systemd-nsresourced.wantedBy = [ "sockets.target" ];
  systemd.sockets.systemd-mountfsd.wantedBy = [ "sockets.target" ];
}
