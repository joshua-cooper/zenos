# First install on a Framework Laptop 13 Pro

Use the second x86-64 Linux computer as the recovery station. Keep both
images there. One 16 GB SD card in a USB reader is enough if you can rewrite
it on that computer even when the Framework is unbootable. The installer
is a **raw disk image**. Ubuntu is the rescue ISO.

## Before changing the laptop

1. Back up personal files, credentials and the source **off the SSD**. Check
   a restore. If the repository is local, commit the intended changes,
   record `git rev-parse HEAD` independently and run
   `git bundle create ~/zenos.bundle --all`. A bundle excludes uncommitted
   files and files outside Git. On the other machine run
   `git clone zenos.bundle zenos`, `git -C zenos fsck --full` and compare
   `git -C zenos rev-parse HEAD` with your record.
2. Obtain and [verify Ubuntu Desktop 26.04 LTS for amd64](https://ubuntu.com/tutorials/how-to-verify-ubuntu).
   Keep its signed checksums. Connect AC power. Check the firmware clock
   and record the boot settings and the SSD model, serial and capacity.
   Have the current OS's disk recovery secret available.
3. On the trusted Linux machine, [install Nix](https://nixos.org/download/#nix-install-linux)
   and enable `nix-command flakes`. Set `sandbox = true` and
   [`sandbox-fallback = false`](https://nix.dev/manual/nix/2.36/command-ref/conf-file.html#conf-sandbox-fallback)
   in the daemon configuration and restart it after changes. Allow at
   least 60 GiB free for the build, scratch files and both images.
   Review the source and lock file. In the checkout run `nix flake check`
   and [build the signer](operations.md#build-and-sign).
4. Sign offline. Ideally [transfer the authenticated closure](operations.md#transfer-over-removable-media)
   into an isolated signing environment. With one trusted Linux installation
   you can disconnect it before unlocking the key volume, but its online
   environment remains part of your trust boundary. Keep the key volume
   locked during builds. Never put it on the installer card.

```sh
# On the signing station with the authenticated store path in $path.
# Use a private, disk-backed work directory with room for two copies of /usr.
umask 077
mkdir -p /out/tmp
export TMPDIR=/out/tmp
"$path/bin/sign-release" --generate-keys /secure/keys
# Record the three hashes and test an encrypted backup before continuing.
"$path/bin/sign-release" /secure/keys /out/zenos-1 /out/zenos-1-usb.raw
```

Generate keys **once**. Keep the [whole key directory](operations.md#prepare-the-signing-station-once)
and a separate encrypted backup. Lock it before reconnecting. The signed
release and installer contain public material only.

## Four writes to the same card

Each time, use **Restore Disk Image** in GNOME Disks on the second
computer. Check the removable **whole device** by model and size, eject
and reconnect it. With `image` set to the source file and `card` to that
whole device, verify the written bytes with
`sudo cmp -n "$(stat -c %s "$image")" "$image" "$card"`.
Stop on any difference. Disconnect unrelated drives.

1. **Ubuntu, before enrollment.** Use [F2 for firmware and F12 for one-time boot](https://guides.frame.work/Guide/Ubuntu+26.04+LTS+Installation+on+the+Framework+Laptop+13+Pro/779).
   Enable **Enforce Secure Boot** with the existing keys. Boot the card,
   choose **Try Ubuntu** and check `mokutil --sb-state`. Confirm the
   keyboard, display, network and internal SSD work. Record the results
   below off the laptop. Leave the SSD untouched.
2. **ZenOS, preflight.** On the second computer open the card's EFI
   partition. Read `README.TXT` and compare `sha256sum db.cer` with the
   offline signer's independent record. In [Framework firmware](operations.md#framework-laptop-13-pro)
   proceed only if you can explicitly **append** this X.509 certificate
   to **db** while keeping the current keys. Never clear or restore
   databases, enter Setup Mode, change PK or KEK, reset the TPM or flash
   firmware to get past this step. Stop if uncertain. Boot ZenOS with F12.
   Check the fingerprint. At the disk prompt enter **CHECK** and wait for
   success. Press Enter to power off.
3. **Ubuntu, after enrollment.** Confirm it still boots with Secure Boot
   enabled. Repeat the commands below. PK, KEK and dbx should match.
   All previous db certificate hashes should remain, plus exactly the
   signer's `db.cer` hash. Compare by hash, since numbering may change.
   Investigate any other difference before touching the SSD.
4. **ZenOS, installation.** Write the same signed raw image and recheck
   the fingerprint. Boot with F12. Follow the [disk prompts](operations.md#boot-the-signed-usb-image).
   Match the internal SSD's model, serial and capacity. Press Enter for
   **128 GiB encrypted swap**. Hibernation remains disabled by lockdown.
   Only the exact `ERASE` confirmation should authorize wiping that disk.
   Wait for readback verification and power off before removing the card.

```sh
# In each Ubuntu live session
mokutil --sb-state
(cd /sys/firmware/efi/efivars && sha256sum PK-* KEK-* dbx-*)
(cd "$(mktemp -d)" && mokutil --db --export && sha256sum DB-*.der)
```

If the original OS fails before the wipe, return **Enforce Secure Boot**
to its original setting. Keep the databases intact. If ZenOS fails after
the wipe, recreate the Ubuntu card on the second computer. Try Ubuntu
first. Reinstall only if you can discard what remains on disk. This path
requires functioning firmware. If setup itself is inaccessible, contact
[Framework support](https://frame.work/support).

## First boot and the next release

The first installation has **no previous slot**. [Enroll disk recovery](operations.md#first-boot)
immediately and keep the homed password separately. Test a cold boot and
the [hardware checklist](validation.md#before-daily-use-on-the-framework)
before relying on it. Keep the recovery machine working through at least
one successful update.

Install [Boxes](https://flathub.org/apps/org.gnome.Boxes) with
`flatpak install --system flathub org.gnome.Boxes`. Use a Linux VM on
encrypted home storage for Git and sandboxed Nix builds. Back up the
checkout independently. [nspawn](desktop.md) also works for ordinary
development. Keep the host store immutable and the signing keys outside
both the laptop and the development VM.

Commit a higher version in `flake.nix`. Rebuild reviewed source on the
trusted builder, sign with the existing keys and omit the USB argument.
Transfer the entire release directory to the laptop, for example with
`scp -r builder:releases/zenos-2 "$HOME/"`. Check the offered version
before installing and [verify the commit after reboot](operations.md#update).

```sh
image-update --check "$HOME/zenos-2"
run0 image-update "$HOME/zenos-2"
systemctl reboot
```

An unblessed update has three boot attempts before fallback. Once the new
policy commits, automatic TPM unlock retires for the old slot. Ship a
higher version to undo a bad change. A valid older EFI signature can
still pass firmware verification.
