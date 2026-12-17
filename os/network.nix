{
  config,
  lib,
  pkgs,
  ...
}:
{
  networking = {
    networkmanager = {
      enable = true;
      settings.keyfile.path = "/var/lib/NetworkManager/system-connections";
      wifi.backend = "iwd";
    };
    nftables.enable = true;
  };

  # Use a single mDNS responder. IPP-over-USB registers on loopback,
  # but the laptop itself should not advertise addresses on the LAN.
  services.avahi = {
    enable = true;
    openFirewall = false;
    nssmdns4 = true;
    nssmdns6 = true;
    settings.publish.publish-addresses = lib.mkForce false;
  };
  environment.etc."avahi/services".source = pkgs.emptyDirectory;
  systemd.services.avahi-daemon.serviceConfig.ConfigurationDirectoryMode = "0555";
  services.resolved.settings.Resolve = {
    MulticastDNS = false;
    LLMNR = false;
  };

  services.firewalld = {
    enable = true;
    settings = {
      CleanupOnExit = false;
      StrictForwardPorts = true;
    };
    # DHCPv6 requests use multicast. The unicast reply to the client's
    # link-local address doesn't match an established connection.
    zones.nixos-fw-default.services = [
      "dhcpv6-client"
      "mdns"
    ];
    # NetworkManager selects this zone only while sharing a connection.
    # Forward client traffic, but omit SSH from the stock hotspot zone.
    zones.nm-shared = {
      target = "ACCEPT";
      protocols = [
        "icmp"
        "ipv6-icmp"
      ];
      services = [
        "dhcp"
        "dns"
      ];
      rules = [
        {
          "@priority" = 32767;
          reject = "";
        }
      ];
    };
  };

  # firewalld acquires the bus name after loading its rules. Verify that
  # it accepted our configuration before bringing up any interfaces.
  systemd.services.firewalld.serviceConfig = {
    Type = "dbus";
    BusName = "org.fedoraproject.FirewallD1";
    ExecStartPost = "${config.services.firewalld.package}/bin/firewall-cmd --state";
  };
  systemd.services.NetworkManager = {
    requires = [ "firewalld.service" ];
    after = [ "firewalld.service" ];
  };
}
