# Validation

Use an x86-64 Linux machine with flakes and access to `/dev/kvm`. The tests
bring QEMU, OVMF, swtpm and the signing tools. No host TPM, firmware writes,
loop devices or root privileges are needed. Use private directories outside
the checkout. Allow ample space for the Nix store and sparse images.

## Build checks

```sh
nix flake check
nix build
nix build .#default.payload --no-link
nix build .#default.payload.partitions .#default.payload.boot --no-link --rebuild
```

[The flake check](../tests/usr.nix) compares filesystems made from
independent files and an optimised store fixture. It extracts the EROFS
image and checks hard links, aliases, modes and a link into `/var`.
Every image build also runs `fsck.erofs --extract` on the full filesystem
before generating the verity tree. This checks that files can be decoded.
The last command asks Nix to reproduce both parts of the unsigned output.
The signed artifacts, GPT and first-boot state are outside that check.

## Independent builds and CI

For each change, start with `nix flake check`. With GitHub Actions use
[read-only permissions and pinned actions](https://docs.github.com/en/actions/reference/security/secure-use).
Keep the release keys and physical signing machine outside CI. For unsigned
builds on main, use a separate disposable runner with enough space. One cold
Linux VM build used about 21 GiB of additional disk, more than the
[14 GB on standard hosted Linux runners](https://docs.github.com/en/actions/reference/runners/github-hosted-runners).
Keep the trusted builder's Nix store warm. Give untrusted jobs no write
access to its cache.

Compare independent builds of the same clean commit, lock file and version.
Require sandboxing on both builders. The store path alone does not prove
that two builds produced identical bytes. Compare these hashes on both
machines, then use the reviewed, trusted builder's signer.

```sh
nix build .#default.payload.partitions .#default.payload.boot -o component
nix hash path "$(readlink component)" "$(readlink component-1)"
```

Keep release approval and version selection manual. Transfer the complete
signed directory via SCP or serve it over HTTPS. The current desktop
`/usr` file alone exceeds the [2 GiB GitHub release asset limit](https://docs.github.com/en/repositories/releasing-projects-on-github/about-releases).

## Automated boots

```sh
nix run .#smoke -- "$HOME/zenos-test"
```

[The suite](../tests/smoke.sh) needs a new directory. It builds three small
releases with the same library as the laptop. It keeps the logs, private
test keys, disks, EFI variables and TPM state together for inspection.
The exit status is authoritative. Some guests fail deliberately.

| Logs | Check |
| --- | --- |
| `rejected.log` | Last of several negative tests for manifest, size and checksum verification |
| `usb/bank.log` and `usb/measurement.log` | Refuse installation without a SHA-256 bank or with an unexpected [credential measured into PCR 12](https://www.freedesktop.org/software/systemd/man/262/systemd-stub.html) |
| `usb/obsolete.log` | Reject a TPM with SHA-256 but without the PolicyAuthorizeNV command |
| `usb/check.log` | Match the SHA-256 of the enrolled certificate and complete preflight without writing a target |
| `usb/certificate.log` | Replace the public certificate on the FAT partition and refuse even the disk prompt |
| `usb/firmware.log` | Reject a mismatched signed firmware reference before disk selection |
| `usb/corrupt.log` | Catch damage inside the USB image before disk selection |
| `usb/source.log` and `usb/cancel.log` | Reject the writable source and an incorrect disk name, leaving the target untouched |
| `usb/small.log` | Reject an undersized target and use the reported minimum for the remaining USB tests |
| `usb/policy-path.log` | Reject a directory in place of the ESP policy file before allocating a TPM index |
| `usb/swap-invalid.log` and `usb/swap-99999.log` | Refuse invalid and oversized first-boot hints before writing a TPM policy or changing the GPT |
| `usb/install.log` and `usb/first.log` | Replace a stray ESP policy and boot with the enlarged installer still attached, including duplicate partition UUIDs |
| `usb/missing.log` and `usb/abort.log` | Refuse to rebind a disk without state or with an incorrect confirmation |
| `usb/foreign.log` | Stop before repart when the installed disk has another board's identity |
| `usb/rebind.log` and `usb/recovered.log` | Restore only the machine-specific partition UUID, compare GPTs and boot again |
| `live/untrusted/*.log` | Secure Boot off, missing TPM, invalid firmware UUID and corrupted EROFS data each block provisioning |
| `live/installer.log` | Reject a busy target, incorrect confirmation, invalid swap size and insufficient space, then install with 2 GiB of swap |
| `first.log` and `install.log` | Provision, verify mounts and TPM policy, retain swap geometry without the ESP hint, check the signed manifest as an unprivileged user and stage B |
| `reseal.log` and `retired-reseal.log` | Reject an unsigned UKI, restore it, interrupt resealing after enrollment, block updates, retry and deny automatic unlock of the old disk |
| `retry.log` | Replace a partially acquired UKI and check GPT read-only flags on both slots |
| `broken-*.log` and `fallback.log` | Reject altered CMS signatures three times and fall back to A |
| `repair.log` and `incomplete.log` | Restage B, alter data outside its header and check the full scan prevents blessing and preserves the TPM policy |
| `unsigned.log` | Strip the counted UKI's signature after firmware verification and leave the entry counted with the previous TPM policy |
| `unhealthy.log` | Check that a failed system service leaves the attempt counter in place |
| `after.log`, `interrupted.log` and `commit.log` | Bless a healthy B, detect damage before a deferred policy commit and retry after repair |
| `replay.log` | Reject automatic unlock with the entire pre-update disk and the current TPM |
| `reuse.log` and `request.log` | Reuse A, test user namespaces and homed in a volatile container, reject a signed downgrade and cancel a reset with an unavailable TPM before retrying |
| `reset.log` and `retired-reset.log` | Recreate state, check the previous home and markers are gone and deny automatic unlock of the old disk |

[The guest probe](../tests/probe.nix) checks more than boot success. It
tries to load the same signed kernel module from writable storage and
verified `/usr`. Only the latter must work. It inspects kernel lockdown,
signature enforcement, the sealed verity keyring,
TPM token fields, encrypted swap, systemd measurements and identity. It
compares the machine-specific `/var` partition UUID with systemd's expected
value and verifies the temporary root mount. The test also
checks that `/etc` is backed by verified EROFS, that executables are regular
files in `/usr`, and that activation and switching scripts are absent.

## GNOME and recovery

```sh
nix run .#vm -- "$HOME/zenos-vm"
```

The desktop VM uses NVMe, an Intel IOMMU, 8 GiB RAM, a 200 GiB sparse disk,
standard VGA and user-mode networking. The guest has emulated Intel HD
Audio with no connection to host audio devices. Close it by shutting down
the guest. A second run reuses the existing disk even if the flake has
changed. Use a new directory for a fresh build.

To test the actual installer and board recovery, start with a new directory
and a blank virtual NVMe disk. The USB drive carries the signed installation
image. Follow the [installation instructions](operations.md#boot-the-signed-usb-image)
inside the guest. Run with `--usb` once for **CHECK** and again to install.
Omit `--usb` to boot the installed disk.

```sh
nix run .#vm -- --usb "$HOME/zenos-usb-vm"
nix run .#vm -- --usb "$HOME/zenos-usb-vm"
nix run .#vm -- "$HOME/zenos-usb-vm"
```

Set `VM_DISK_SIZE` on the first USB run to test other capacities, for
example `VM_DISK_SIZE=8001563222016` for an 8 TB virtual drive. The default
is 200 GiB. The file is sparse. Actual writes still use host storage.

1. At the disk wizard, skip once and check that Enter returns to the wizard.
   Enroll a test disk passphrase. Create the first user and log into GNOME.
   Check `systemctl --failed` and `systemctl --user --failed`.
   Before authorizing any administrative commands, run
   `run0 --no-ask-password id -u` in a new terminal and expect access denied.
   Run `run0 id -u` and authenticate. Expect `0`. Repeat in the same shell
   and expect `0` again, possibly without another prompt.
   Check that `sysctl kernel.core_pattern kernel.core_uses_pid` reports an
   empty pattern and zero.
2. Open Files and Software. Install a Flatpak, start it and exercise a file
   chooser. Add an IBus input source and enter non-Latin text. Check the
   [container recipes](desktop.md).
3. Create a file in the home and change the time zone. Run `systemctl suspend`
   inside the VM, wake it with Enter and unlock the screen. Confirm both
   entry into `s2idle` and exit in `run0 journalctl -b -k -g 'PM: suspend'`.
   Reboot and check automatic unlock, login, hostname and the persisted
   settings.
4. In a disposable VM with a known recovery method, shut down completely.
   Move the VM's `tpm` directory aside and create an empty `tpm` directory
   in its place. Keep the disk, UUID and firmware variables. Follow the
   [recovery steps](operations.md#recover-tpm-unlock) and verify that the
   next boot unlocks automatically. Never do this to a physical TPM.
5. To simulate a board replacement, use another powered-off copy with a
   fresh virtual TPM and a new `uuid` from `uuidgen`. Retain the trusted
   firmware variables. Use `--usb` again to boot the
   [matching USB](operations.md#recover-after-a-motherboard-replacement)
   and rebind the disk. Verify a new hostname, the original file and a
   second boot without the disk passphrase. Compare the exact home size
   with `run0 stat -c %s "/home/$USER.home"` before and after moving.
6. On separate disposable copies with a working recovery passphrase,
   rename `/boot/loader/pcrlock.json` or replace its contents with invalid
   JSON. Each reboot should ask for the passphrase. Check the reason in
   `run0 journalctl -b -u systemd-cryptsetup@var`, recover with
   `run0 image-reseal` and verify another reboot unlocks automatically.

Firmware setup in a VM uses a disposable key for PK, KEK and db to keep
the test isolated. This is unsuitable as a hardware enrollment procedure.
Retire private test directories when finished.

### Update a desktop VM

Keep a file and a Flatpak to check after the update. Shut down the VM,
increase the laptop `version` in [flake.nix](../flake.nix) and build again.
Use the test keys from this VM. Use a fresh `update` directory each time.

```sh
vm="$HOME/zenos-vm"
nix build
result/bin/sign-release "$vm/keys" "$vm/update"
nix run .#vm -- --share-update "$vm"
```

This exposes only `update` as a [read-only 9p share](https://www.qemu.org/docs/master/system/invocation.html).
Inside the guest, stage the update and shut down.

```sh
run0 mount --mkdir -t 9p -o trans=virtio,msize=512000,ro,nodev,nosuid,noexec release /run/release
run0 image-update /run/release
systemctl poweroff
```

To test a failed greeter before the successful boot, run the VM once
without a graphics card. Sign in on the serial console, wait for
`gdm-ready.service` to time out and check that the new entry in
`run0 bootctl list` still has two tries left. Shut down with
`run0 systemctl poweroff`.

```sh
VM_VGA=none QEMU_DISPLAY=none nix run .#vm -- "$vm"
```

Boot normally with `nix run .#vm -- "$vm"`. Follow the
[update checks](operations.md#update) and verify the file and Flatpak.

### Wi-Fi without physical radios

In a disposable desktop VM, use two simulated radios. Let both appear in
`nmcli device`, then start the hotspot. Wait for `TestNet` to appear in the
client scan before connecting.

```sh
run0 modprobe mac80211_hwsim radios=2
nmcli device
key=$(uuidgen)
nmcli device wifi hotspot ifname wlan0 con-name LabAP ssid TestNet password "$key"
nmcli device wifi list ifname wlan1 --rescan yes
nmcli device wifi connect TestNet ifname wlan1 password "$key" name LabClient
ip -br -4 addr
run0 firewall-cmd --get-active-zones
```

Expect a DHCP lease on `wlan1`. Only `wlan0` should be in `nm-shared`.
Bring down `LabClient` and `LabAP` with `nmcli connection down` and check
the zone disappears. Reboot, load the module again and reconnect with
`nmcli connection up LabAP` and `nmcli connection up LabClient` to check
that the profiles survived.

## Before daily use on the Framework

VM tests do not establish hardware compatibility. Start on a spare disk
if available. For a single internal disk, [rehearse recovery first](rollout.md).

- Check the firmware trust database, SHA-256 TPM event log, boot selection
  and recovery after a cold start. Run `bootctl status`, `run0 systemd-analyze
  nvpcrs` and `run0 veritysetup status usr`. Expect a signed mapping.
- The Framework profile [disables DMA through PCI bridges during EFI handoff](https://github.com/torvalds/linux/blob/v7.3/drivers/firmware/efi/Kconfig#L197-L219).
  Test boot from USB and NVMe with your firmware and dock. If devices stop
  working during handoff, test a separately signed build without
  `efi=disable_early_pci_dma` before committing to an installation.
- Check `journalctl -b -k` for firmware or driver errors, Intel IOMMU
  translation and strict invalidation. Test USB4 authorization and the
  internal keyboard in the recovery wizard. Attach a USB drive before
  power-on and while locked, then reconnect after signing in.
- On a managed IPv6 network, check `nmcli -f IP6,DHCP6 device show` for
  a DHCPv6 lease and a route. Check the active zone with
  `run0 firewall-cmd --list-all`. Expect only `dhcpv6-client` under services.
- Exercise the panel, external displays, sleep and wake, charging, Wi-Fi,
  Bluetooth, speakers, microphone, camera, touchpad and fingerprint sensor.
  Test firmware updates only with backups and a working recovery method.
- Verify encrypted swap capacity and that hibernation stays unavailable
  under lockdown. Confirm a powered-off home cannot be opened without
  credentials.
- Test an actual signed update while preserving a user file and Flatpak.
  Verify the boot and TPM commit logs. Keep destructive fallback, replay and
  factory-reset testing on expendable disks.
