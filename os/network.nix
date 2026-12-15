{ config, ... }:
{
  networking = {
    networkmanager = {
      enable = true;
      settings.keyfile.path = "/var/lib/NetworkManager/system-connections";
      wifi.backend = "iwd";
    };
    nftables.enable = true;
  };

  # Resolve multicast names without advertising the laptop.
  services.avahi.enable = false;
  services.resolved.settings.Resolve = {
    MulticastDNS = "resolve";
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
    zones.nixos-fw-default.services = [ "dhcpv6-client" ];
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
