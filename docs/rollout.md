# First install on a Framework Laptop 13 Pro

Write the signed ZenOS image to the SD card **once**. Boot it twice,
first for a read-only check and then to install directly to the internal
SSD. The USB carries the installer, public certificate, firmware checks
and complete OS. It runs offline. No other distribution is required.
Keep a copy of the signed image on the second x86-64 Linux computer so
you can rewrite the card if the Framework cannot boot.

For [two provisioned YubiKeys](yubikey.md), use the hardware signing
guide in place of the software key generation and signing steps below.

## Before changing the laptop

1. Back up personal files, credentials and the source **off the SSD**. Check
   a restore. If the repository is local, commit the intended changes,
   record `git rev-parse HEAD` independently and run
   `git bundle create ~/zenos.bundle --all`. A bundle excludes uncommitted
   files and files outside Git. On the other machine run
   `git clone zenos.bundle zenos`, `git -C zenos fsck --full` and compare
   `git -C zenos rev-parse HEAD` with your record.
2. Connect AC power. Check the firmware clock and record the boot settings
   and SSD model, serial and capacity. Have the current OS's disk recovery
   secret available. While the original keys are still in place, run
   `bash lib/firmware-id.sh > ~/firmware-id` from the checkout on the Framework.
   Copy this [public reference](operations.md#optional-firmware-reference)
   to the signing computer. Verify the value there against the original.
3. On the trusted Linux machine, [install Nix](https://nixos.org/download/#nix-install-linux)
   and enable `nix-command flakes`. Set `sandbox = true` and
   [`sandbox-fallback = false`](https://nix.dev/manual/nix/2.36/command-ref/conf-file.html#conf-sandbox-fallback)
   in the daemon configuration and restart it after changes. Allow at
   least 60 GiB free for the build, scratch files and release.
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
"$path/bin/sign-release" /secure/keys /out/zenos-1 /out/zenos-1-usb.raw "$(cat firmware-id)"
```

Generate keys **once**. Keep the [whole key directory](operations.md#prepare-the-signing-station-once)
and a separate encrypted backup. Lock it before reconnecting. The signed
release and installer contain public material only.

## Write the card once

The `*-usb.raw` file is a whole-disk image. In GNOME Disks on the second
computer, check the USB reader and card by model and size. Choose
**Restore Disk Image**. This erases the card. Eject and reconnect it.
With `image` set to the source file and `card` to the whole removable
device, check the written bytes before mounting its EFI partition.

```sh
sudo cmp -n "$(stat -c %s "$image")" "$image" "$card"
```

Read `README.TXT` on the EFI partition. Run `sha256sum db.cer` there.
Check `backup.cer` too if present. Compare each hash with the offline
signer's independent record. Stop on any mismatch.
Eject the card. Disconnect unrelated drives from the Framework.

## Enroll and boot twice

1. Insert the card and tap **F2**. Under [Administer Secure Boot → DB Options](operations.md#framework-laptop-13-pro),
   proceed only if firmware explicitly supports **appending** the card's
   `db.cer` as an X.509 certificate to **db**. Append `backup.cer` too if
   present. Preserve the current keys.
   Never clear or restore databases, enter Setup Mode, change PK or KEK,
   reset the TPM or flash firmware to get past this step. Stop if unsure.
   Enable **Enforce Secure Boot** and save. The installer cannot establish
   its own trust before firmware launches it.
2. Tap **F12** and boot the USB. Compare the displayed SHA-256 with the
   signer's record. Expect confirmation that PK, KEK, dbx and the other
   db certificates match the signed reference. Verify the SSD is listed.
   At the destination prompt enter **CHECK**. Wait for the installer,
   Secure Boot and TPM checks to pass. Press Enter to power off. No disk
   was selected. This cannot prove that the installed system will boot.
3. Boot the **same card** with F12. Recheck the fingerprint and follow
   the [disk prompts](operations.md#boot-the-signed-usb-image). Match the
   internal SSD's model, serial and size. Accept **128 GiB encrypted swap**
   with Enter. Lockdown still prevents hibernation. Type the exact
   `ERASE` confirmation only when ready to lose the entire disk. Wait
   for readback verification and power off before removing the card.

## If boot fails

Before the wipe, return **Enforce Secure Boot** to its original setting
if needed to boot the old OS. Leave the databases intact. After the wipe,
use the same card for **CHECK** or reinstallation. A reinstall erases the
whole disk again. Keep the second computer able to build and sign a
corrected version. A previously signed reference can stop matching after
a genuine firmware change. Investigate before signing another one.

The USB cannot unlock an existing encrypted home, repair firmware or
recover erased data. An independent rescue image is an optional fallback
if the ZenOS boot path itself fails. If firmware setup is inaccessible,
contact [Framework support](https://frame.work/support).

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
