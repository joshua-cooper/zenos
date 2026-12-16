# Using ZenOS

## Accounts and input

The console wizard creates one administrator with an encrypted home.
For an administrative command, use [run0](https://www.freedesktop.org/software/systemd/man/262/run0.html),
for example `run0 bootctl status`. GNOME shows authentication prompts on
the desktop. On a console they appear in the terminal. A later command
in the same shell may reuse a recent authorization. The laptop image omits
`sudo`.

Use the account password for a cold login. A fingerprint cannot unlock
a closed LUKS home. On the Framework, an enrolled fingerprint can unlock
an active GNOME session and authenticate polkit prompts.

Use [homectl](https://www.freedesktop.org/software/systemd/man/262/homectl.html)
to manage accounts and home sizes. GNOME's Users panel has limited support
for homed. Prefer `homectl passwd` when changing the password. Back up home
data while logged in. The first home reserves 90% of the available pool.
It keeps the space on logout. This leaves room for filesystem metadata
and avoids allocating the whole image again at login. Use `df -h /home`
to check space for additional accounts. Inside your home, `df -h "$HOME"`
reports space for your files.

```sh
homectl inspect "$USER"
homectl passwd "$USER"
run0 homectl create alice --storage=luks --fs-type=btrfs --disk-size=50G \
  --rebalance-weight=off --auto-resize-mode=off --luks-offline-discard=no
```

The extra account has no administrator group by default. Adjust the example
size to fit available space on `/home`.

**Locking the screen or suspending leaves the home key in memory.**
GNOME's lock screen runs inside the session. Suspending the home requires
[reauthentication from outside that session](https://www.freedesktop.org/software/systemd/man/262/pam_systemd_home.html)
to avoid hanging on home access. Close all sessions and containers using
the home and log out to let homed deactivate it. Power off before leaving
the laptop unattended if access to its memory is a concern.

Use **Settings → Keyboard → Input Sources** to add layouts or IBus engines.
Switch with Super+Space. Engines include Pinyin, Chewing, Hangul, Mozc,
Bamboo and m17n. Choose a display language and regional formats in
[Region & Language](https://help.gnome.org/gnome-help/session-language.html),
then sign out and back in. The language applies to the account. The
system default remains in the image. Time zone changes in Settings
persist on encrypted `/var`.

## Display brightness

The Framework profile connects the ambient light sensor to GNOME.
Choose [Automatic Screen Brightness](https://help.gnome.org/gnome-help/power-autobrightness.html)
in **Settings → Power → Power Saving**. To check the sensor, run
`monitor-sensor --light` from the active session and cover and uncover
the sensor. The reported light level should change.

## Networking

Use Settings for Wi-Fi, Ethernet and hotspots. NetworkManager stores
system connections on encrypted `/var`. The desktop uses iwd for Wi-Fi
and systemd-resolved for DNS. It can look up multicast names without
advertising its own.

On ordinary connections the [firewall](../os/network.nix) permits
[DHCPv6 replies](https://github.com/firewalld/firewalld/blob/v2.5.2/config/services/dhcpv6-client.xml)
to the link-local address on UDP port 546. Other unsolicited TCP and
UDP traffic stays blocked. When you share a connection, NetworkManager assigns the
sharing interface to a dedicated [zone](https://firewalld.org/documentation/man-pages/firewalld.zone.html).
Clients can use DHCP, DNS and ICMP on the laptop and reach the upstream
network through it. Check current assignments with
`run0 firewall-cmd --get-active-zones`. If firewalld fails its startup
check, NetworkManager stays offline. See `run0 systemctl status firewalld`
and `/var/log/firewalld`.

## USB devices

The Framework profile starts Linux with [USB authorization](https://docs.kernel.org/usb/authorization.html)
limited to ports reported as hardwired. Use the built-in keyboard for
recovery. The USB installer needs external storage and omits this restriction.

[USBGuard](https://usbguard.github.io/documentation/configuration) preserves
the initial authorization decisions. The greeter and locked GNOME session
block newly attached storage. Sign in and reconnect external devices to
use them. GNOME can allow input devices, hubs and internal peripherals
while locked. Check decisions with `run0 usbguard list-devices`.

The [desktop policy](../os/usb.nix) gives active local sessions permission
to change runtime parameters and authorize devices. This supports GNOME’s
USB protection settings. A logged-in user can change those settings.

## Apps

Use GNOME Software to install and update Flatpaks. Flathub is configured as
a system remote. Files provides the native file chooser used by desktop
portals, and GNOME Console opens a host shell. A web browser, document
editors and other applications can be installed at runtime.

```sh
flatpak remotes --show-details
flatpak install --system flathub org.gnome.Calculator
flatpak run org.gnome.Calculator
flatpak info --show-permissions org.gnome.Calculator
flatpak update
```

Review app origins and permissions. System installs live under `/var/lib/flatpak`
and app data normally lives in `~/.var/app`. OS updates leave both in place.
Back up data separately before a factory reset.

For a portal-aware app with broad filesystem access, close it and save a
[per-user override](https://docs.flatpak.org/en/latest/flatpak-command-reference.html).
For example, to restrict Text Editor while preserving its GVfs access, run

```sh
flatpak install --system flathub org.gnome.TextEditor
flatpak override --user --nofilesystem=host org.gnome.TextEditor
flatpak info --show-permissions org.gnome.TextEditor
flatpak run org.gnome.TextEditor
```

Save `example.txt` in Home through the file chooser and check it in Files.
The app sees a portal path. Passing the host path directly on the command
line can open a blank document. To inspect the grant and reopen the file
from a terminal, use [file forwarding](https://docs.flatpak.org/en/latest/flatpak-command-reference.html).

```sh
flatpak document-info "$HOME/example.txt"
flatpak run --file-forwarding org.gnome.TextEditor @@ "$HOME/example.txt" @@
```

Avoid one-run filesystem restrictions for editing real documents. The
[portal checks installed permissions](https://github.com/flatpak/xdg-desktop-portal/blob/1.22.1/document-portal/document-portal.c#L748-L788).
With `flatpak run --nofilesystem=host:reset`, a save can appear to succeed
inside the temporary sandbox and disappear when the app exits.

## A temporary machine using the host OS

[The volatile example](https://0pointer.net/blog/running-an-container-off-the-host-usr.html)
uses a temporary root with the host's `/usr`. The name `volatile` selects
[the supplied nspawn settings](../os/containers.nix).

```sh
run0 systemd-nspawn -M volatile -D / --bind-user="$USER" -b systemd.firstboot=no
```

At the console, log in with the host user and password. From another host
terminal, `run0 machinectl poweroff volatile` stops the container. The root
filesystem disappears. **Changes in the bound home persist.** Use this only
for trusted code. `--bind-user` exposes the writable home and user record,
including password material. This invocation shares the host network.

## A persistent Fedora toolchain

For development that needs packages, import a separate Fedora user space
with [importctl](https://www.freedesktop.org/software/systemd/man/262/importctl.html).
This example uses a mutable remote tag. Pick a trusted image and verify its
provenance before running it with privileges.

```sh
run0 importctl -m pull-oci quay.io/fedora/fedora:45 dev
run0 systemd-nspawn --timezone=off -M dev dnf -y install make
run0 systemd-nspawn --timezone=off -M dev make --version
run0 systemd-nspawn --timezone=off -M dev
```

Type `exit` to stop the shell. The filesystem and installed packages remain
under `/var/lib/machines`. Manage container updates separately. This rootful
example shares the host network and has no host home binding.

For a per-user image with an isolated network, the following works without
a root shell. The import needs connectivity. The shell has no external
network unless you configure it.

```sh
importctl --user -m pull-oci quay.io/fedora/fedora:45 sandbox
systemd-nspawn --user -M sandbox --private-network
```

[nspawn](https://www.freedesktop.org/software/systemd/man/262/systemd-nspawn.html)
shares the host kernel. Use a separate VM for untrusted workloads.
