# Release and recovery

Use a trusted x86-64 Linux builder with flakes enabled. Run the
[VM tests](validation.md) first. Keep keys, build links, release directories
and VM state separate. Never put private keys or real user data in this
checkout, Nix expressions, build arguments or the store.

## Prepare the signing station once

First [build and authenticate the signer](#build-and-sign).
Use a trusted offline machine and a private encrypted volume mounted at
`/secure`. The files are unencrypted inside that volume. Check the clock.
Run this once, outside Nix, with the verified signer path. A new directory
is required. The signer includes [ukify](https://www.freedesktop.org/software/systemd/man/262/ukify.html)
and OpenSSL.

```sh
"$path/bin/sign-release" --generate-keys /secure/keys
```

| Private key | Purpose | Public material |
| --- | --- | --- |
| `db.key` | Sign systemd-boot, UKIs, the kernel integrity policy and the optional fwupd EFI helper | `db.crt`, or `db.cer` in DER form for firmware |
| `pcr.key` | Authorize the measured initrd phase | `pcr.pem` |
| `verity.key` | Sign the root hash and release checksums | `verity.crt`, also needed by the installer |

Keep all three private keys and their matching `db.crt`, `pcr.pem` and
`verity.crt` in the signing directory. The signer checks each pair and
rejects key reuse across roles before creating the release directory.

Keep the three printed SHA-256 file hashes independently. Test restoring
a separate encrypted backup of the entire directory before enrollment.
Reuse the same keys for updates. The [generator](../lib/keys.sh) creates
certificates valid for 3650 days. Plan key rotation with access to recovery
and firmware settings.
Treat these certificates as pinned keys. In our OVMF tests the boot and
update checks still passed after the certificates expired. Never rely on
expiry for revocation or enroll a VM test key in real firmware.

## Build and sign

Set a new, increasing version in [flake.nix](../flake.nix) for each release.
Keep the image ID, slot sizes and `system.stateVersion` stable.
Record the Git revision and the signer store path. Do this in a clean tree.

```sh
nix build
nix build .#sign -o signer
path=$(readlink signer)
printf '%s\n' "$path"
```

The signing closure includes the unsigned filesystem, tree, boot components
and tools. For a separate station, transfer that closure as described below.
Run the signer on the offline machine, passing a **new** release directory
and a **new** filename for the USB image.

```sh
"$path/bin/sign-release" /secure/keys /out/zenos-1 /out/zenos-1-usb.raw
```

Here `path` is the authenticated store path from `readlink signer`. A trusted
offline builder can run `result/bin/sign-release` directly. Omit the final
argument for an update alone. On failure use fresh destinations.
Publish the **contents** of the output directory together,
including `SHA256SUMS` and `SHA256SUMS.p7s`. Preserve the exact file names.
Authenticate `verity.crt` independently of the supplied directory or server.

### Transfer over removable media

The signer is executable code with access to private keys. Authenticate the
builder, review the sources and trust its build environment first. A Nix
cache signature attests to a store object. It cannot establish that a
compromised builder made safe software.

Provision a separate [Nix cache key](https://nix.dev/manual/nix/latest/command-ref/new-cli/nix3-key-generate-secret)
on the trusted builder once, outside the checkout.

```sh
umask 077
nix key generate-secret --key-name zen-builder-1 > /secure/builder.key
nix key convert-secret-to-public < /secure/builder.key > /secure/builder.pub
```

For each build, export to a fresh directory on the transfer medium.

```sh
path=$(readlink signer)
nix copy --to "file:///mnt/usb/cache?compression=zstd&secret-key=/secure/builder.key" "$path"
```

On the signing station use an independently authenticated `builder.pub` and
`path`. With a trusted Nix account and an isolated store, import and
[verify the entire closure](https://nix.dev/manual/nix/latest/command-ref/new-cli/nix3-store-verify).
Stop on any verification error. The example uses the official multi-user
Nix installation. Its daemon ignores a regular user's override of
[`trusted-public-keys`](https://nix.dev/manual/nix/2.36/command-ref/conf-file.html#conf-trusted-public-keys).
Use administrator privileges only for import and verification. Keep the
key volume locked until both commands succeed.

```sh
pub=$(cat /trusted/builder.pub)
cache=file:///mnt/usb/cache
nixbin=/nix/var/nix/profiles/default/bin/nix
sudo "$nixbin" --extra-experimental-features nix-command copy \
  --trusted-public-keys "$pub" --from "$cache" "$path"
sudo "$nixbin" --extra-experimental-features nix-command store verify \
  --recursive --sigs-needed 1 --trusted-public-keys "$pub" --substituter "$cache" "$path"
```

The [substituter](https://nix.dev/manual/nix/2.36/command-ref/new-cli/nix3-store-verify)
supplies signatures for paths already installed locally. Verification
still checks their contents. Use a command-scoped cache key. Never add
a release signing key to Nix.

### Optional firmware reference

For a first installation, capture the target's trust settings **before**
adding the ZenOS certificate. From the running Linux system with Bash,
coreutils and mokutil, run this in the checkout.

```sh
bash lib/firmware-id.sh > ~/firmware-id
```

Transfer this public value to the offline signer. Authenticate it like
the source revision. Pass the digest as the fourth argument to make a
USB image that checks those settings.

```sh
"$path/bin/sign-release" /secure/keys /out/zenos-1 /out/zenos-1-usb.raw "$(cat firmware-id)"
```

The reference lives in the signed installer. It covers the PK, KEK and
dbx variables and the X.509 certificates exported from db. The installer
excludes one exact match for the new certificate and compares the rest
regardless of order. It does not track individual EFI file hashes in db.
On a mismatch it offers no disk operations, including REBIND. Investigate
the change first. For a different board or an intentional firmware change,
prepare fresh media with the original keys and an appropriate reference,
or omit the fourth argument for general-purpose media. The installed OS
and updates are independent of this installer check.

## Install

**Installing erases a whole disk.** Back up all data, test restoration and
keep a way to rewrite the ZenOS USB. A spare target lets you test
first boot without losing the original installation. For a single disk,
follow the [Framework rollout](rollout.md). The installer runs offline
with public keys only.

1. Check for a stable SMBIOS product UUID, UEFI Secure Boot in user mode
   and TPM 2.0 with a SHA-256 bank and `PolicyAuthorizeNV`. Add the public Secure Boot
   certificate (`db.cer` for DER) to the firmware **db** using a supported
   owner enrollment method. The root of the USB's writable EFI partition
   contains `db.cer` for firmware import and `README.TXT` with instructions.
   Compare the SHA-256 fingerprint with the one printed by the offline
   signer, using an independent record. The installer needs this trust
   before it can start. It never enrolls keys.
   Linux needs the certificate in its platform keyring to
   verify the integrity policy. Enrolling individual EFI file hashes alone
   is insufficient. Preserve PK, KEK, dbx,
   existing trust needed for recovery and a way to restore the firmware
   settings. This project does not write firmware keys. If the firmware
   cannot add the certificate safely, stop here.
2. Identify the target by model, serial and size. Disconnect unrelated drives.
   Use a whole disk with 512-byte logical sectors. For the laptop profile
   allow at least 169 GiB total with the default swap size, preferably
   much more for applications and homes.

### Framework Laptop 13 Pro

For [Intel Core Ultra Series 3 firmware](https://resources.frame.work/downloads/laptop-13-pro/intel-core-ultra-3/),
tap **F2** at power-on. Framework's
[firmware screen](https://d3t0tbmlie281e.cloudfront.net/igi/framework/VnWwsfRNoESeXIXe.medium)
shows **Administer Secure Boot → DB Options**. Look for an option to
append an X.509 certificate. Older [Framework firmware](https://community.frame.work/t/secureboot-setup-mode/14889)
accepted DER files named `*.cer` under **Enroll Signature**. The exact import
steps on BIOS 3.04 are unverified. Do not clear or restore the databases
to try to enable this option. Restoring defaults can lose newer revocations.

ZenOS needs **Enforce Secure Boot** enabled. Use **F12** at power-on for
the [boot menu](https://guides.frame.work/Guide/NixOS+on+the+Framework+Laptop+13+Pro/780).
The ordinary NixOS installer's advice to disable Secure Boot does not
apply to this signed USB.

### Boot the signed USB image

1. Choose a disposable USB drive larger than the `*-usb.raw` file. In
   [GNOME Disks](https://os.gnome.org/docs/install.html), select the **USB device**
   and choose **Restore Disk Image**. Write the raw image. This overwrites
   the USB drive. Let it finish and eject it.
   Keep the signing keys on the offline station.
2. Boot the USB drive from the UEFI boot menu with Secure Boot enabled.
   The installer compares the certificate in the signed UKI with both the
   firmware db and the copy on the USB. Check the displayed SHA-256 against
   your independent record. It also checks any signed
   [firmware reference](#optional-firmware-reference) and the full image
   before asking for a destination.
   Enter **CHECK** at the destination prompt to verify the installer,
   TPM capabilities and measured boot log without selecting a disk.
   Press Enter to power off. This cannot test TPM enrollment or the
   installed boot path.
3. Boot the USB again. Compare the listed disks with your records and
   enter the whole-disk path exactly as shown. An empty destination cancels.
   The installer repeats the checks before offering to erase the disk.
   Press Enter for 128 GiB of swap or type another whole number of GiB.
   Check the displayed partitions
   and type the exact `ERASE` confirmation only for the intended disk.
4. Wait for the installer to read back the boot files, signature and
   verified filesystem. After **Installed**, press Enter to power off,
   remove the USB and boot the installed disk. If verification fails,
   investigate the media and disk before attempting another install.

The installer leaves space for [first boot](#first-boot) and installs
`EFI/BOOT/BOOTX64.EFI`. Some firmware needs an explicit boot entry for
`EFI/systemd/systemd-bootx64.efi`. The provisioning hint cannot resize an
existing swap partition.

### Alternative live Linux installation

Use a trusted live Linux system with Nix and a matching build of `.#install`.
Unmount all target partitions, disable swap on the target and stop any other
users of the disk. Keep the release and temporary files off the target.
Allow space for one staged release and a temporary ESP, for example 16 GiB
with the laptop layout. Repart writes directly to the selected disk.

```sh
nix build .#install -o result-install
lsblk -o NAME,MODEL,SERIAL,SIZE,TYPE,LOG-SEC,FSTYPE,MOUNTPOINTS
sudo env TMPDIR=/mnt/scratch result-install/bin/install-image \
  /trusted/verity.crt /mnt/releases/zenos-1 /dev/disk/by-id/REPLACE-ME
```

Check the resolved disk before entering the exact `ERASE` confirmation.
Wait for readback verification and the **Installed** message.
Append a fourth argument to `install-image` or `assemble` to set the swap
size in GiB, for example `32`.

To produce a **file only**, use the matching assembler with a new filename.

```sh
nix build .#assemble -o result-assemble
result-assemble/bin/assemble /trusted/verity.crt /mnt/releases/zenos-1 /out/zenos.raw
```

This file contains the ESP and both OS slots. It needs more disk space for
state before booting. The installer handles that layout and the backup GPT.
Use `.#vm` for an already expanded test disk.

## First boot

Keep physical control during setup. Boot locally with Secure Boot enabled.
The initrd creates encrypted `/var` and swap, provisions the home pool and
enrolls the TPM. The root filesystem itself is temporary. Store documents
inside your encrypted home. On the Framework use the built-in keyboard.
External USB devices can be unavailable during recovery.

- **Enroll an additional disk recovery method immediately.** Choose the
  generated recovery key and record it securely off-device, or use a long,
  unique disk passphrase. Confirm successful enrollment before continuing.
  The password checker only advises. On the laptop, if you skip or
  enrollment fails, press Enter to try again. **Choosing `TPM ONLY`
  can leave you locked out after a firmware or TPM change.** Once the
  system account database exists, the initrd no longer offers
  unauthenticated enrollment at the console.
- Create the first homed user in the console wizard. This user belongs to
  `wheel`. The user password unlocks a separate encrypted home. The disk
  recovery key alone cannot recover it. Keep a separate backup.
- After signing into GNOME, inspect the slots and boot state, then test a
  cold boot before relying on the machine. Authorize each `run0` command
  with the administrator's **account** password.

```sh
run0 systemd-cryptenroll /dev/disk/by-designator/var-luks
systemd-id128 -u var-partition-uuid
lsblk -ndo PARTUUID /dev/disk/by-designator/var-luks
run0 bootctl status
run0 veritysetup status usr
systemctl --failed
swapon --show
```

The two partition UUID commands should agree. Check that
`systemd-cryptenroll` lists a recovery method as well as `tpm2`. If only
`tpm2` is present, back up any data while the machine still unlocks.
Changing the TPM or firmware trust settings could lock you out. The
home password cannot unlock `/var`. See [desktop use](desktop.md) for
apps and containers.

## Update

Run from the installed OS with a complete release directory or an HTTPS
base URL containing the same files. The source can be untrusted. Protect
the installed trust anchors and the running system.

Check a release without administrator access. For a local source the two
manifest files must be readable by your account.

```sh
image-update --check /mnt/releases/zenos-2
```

This reads only `SHA256SUMS` and `SHA256SUMS.p7s`, authenticates the file
list and shows the running and offered versions. A server can withhold
updates or serve an older, valid manifest. Check the expected version.

To install, leave room in `/var/tmp` for the entire release. Keep the disk
recovery method available. `image-update` checks the manifest again and
refuses an equal or older version before fetching the payload.

```sh
run0 image-update /mnt/releases/zenos-2
systemctl reboot
```

After boot check the selected release, failed units and the commit.

```sh
grep '^IMAGE_' /etc/os-release
run0 bootctl list
systemctl --failed
run0 journalctl -b -u gdm-ready.service -u systemd-boot-check-no-failures.service
run0 journalctl -b -u systemd-bless-boot.service -u image-commit.service
```

The new entry starts with three tries. The Framework profile waits up to
one minute for GNOME Shell to start at the login screen. You do not need
to sign in. Before accepting the entry, the OS checks for failed services,
checks the installed EFI signatures and verifies all of `/usr`. Allow time
for a full read of the image. Failed starts consume tries on
subsequent boots. An initrd error may require a manual restart. Once the
attempts run out, systemd-boot can select the previous working version.
From there, repair with a complete release. After the new boot is blessed
and the TPM policy committed, the previous version loses automatic unlock.
A deferred commit is retried on a later boot. Resolve failed units first.
Do not use `systemd-sysupdate` directly, as that bypasses verification and
the policy transition in `image-update`.

### Firmware updates

The Framework profile includes [fwupd](https://github.com/fwupd/fwupd/blob/2.1.10/plugins/uefi-capsule/README.md).
Some firmware can consume update capsules directly from the ESP. For systems
that require an EFI helper, the offline signer includes a signed copy in
the UKI. fwupd can use it with the enrolled certificate and no shim.
Check device support with `fwupdmgr get-devices`.

Connect power and complete any pending OS update before updating firmware.
Keep the recovery key and signed installer available. Changes to firmware
or Secure Boot policy can require recovery and resealing. Verify trust
settings again before entering a recovery key.

## Recover TPM unlock

Unexpected recovery prompts may indicate tampering. Check the firmware
trust settings and the expected signed boot path before entering a secret.
After a known TPM replacement or policy change, unlock with the recovery
method, sign in to the current trusted release and run the following.

```sh
run0 image-reseal
run0 systemd-cryptenroll /dev/disk/by-designator/var-luks
```

Supply the disk recovery secret when asked by cryptenroll. Check for both
a TPM slot and a recovery slot. Reboot and verify automatic unlock. Resealing
replaces TPM slots and retires the old policy on the same TPM. Protect a
replaced TPM and old disk backups together. Resealing cannot recover a
missing disk key or a lost home password.

If resealing stops partway through, keep the firmware settings unchanged,
resolve the reported error and run `run0 image-reseal` again. You may
need the disk recovery secret again. Leave both policy files in
`/var/lib/systemd` in place. Updates and factory reset stay blocked until
resealing finishes. Keep older disk backups secure throughout this window.

### Recover after a motherboard replacement

If the firmware product UUID changed, the installed OS will no longer
discover the existing `/var`. Its [GPT partition UUID](https://www.freedesktop.org/software/systemd/man/262/systemd-id128.html)
is specific to the old machine. A TPM replacement alone needs only the
[unlock procedure above](#recover-tpm-unlock).

1. Back up the disk. Restore firmware trust in the original signing
   certificate, check its fingerprint and boot a trusted signed ZenOS USB.
2. At **Destination disk**, enter **REBIND**. At **Installed disk**, enter
   the whole-disk path. Check the model, serial and the encrypted
   `zenos-var` entry. Cancel if you see an installation or swap prompt.
3. Type the exact `REBIND` confirmation. This changes only the partition
   UUID. It keeps the LUKS header and data in place. The USB cannot unlock
   the disk. Never enter a recovery secret there.
4. Power off, remove the USB, then boot the installed OS. Use the disk
   recovery method and the original home password. Run `run0 image-reseal`
   and verify automatic unlock on a cold boot. Expect the machine ID and
   default hostname to change.

## Factory reset

**This destroys local state, including user homes, installed apps, containers
and disk recovery slots.** Back up first. Resolve any TPM recovery or pending
update before starting. From the running trusted OS, start the
[factory reset](https://www.freedesktop.org/software/systemd/man/262/systemd-factory-reset.html).
This command requests the reset, retires the local TPM policy and **reboots
immediately**.

```sh
run0 systemctl start factory-reset.target
```

If the TPM operation fails repeatedly, the service tries to cancel the
request. If reboot fails, **treat the next boot as destructive** until
you have checked the firmware request.

```sh
run0 journalctl -b -u systemd-factory-reset-reboot
run0 /usr/lib/systemd/systemd-factory-reset status
```

If the status is `pending` and you want to keep the data, use
`run0 /usr/lib/systemd/systemd-factory-reset cancel` and recheck the
status before rebooting. Keep the recovery key available. Cancellation
cannot restore a TPM index that was already removed.

Once the reset completes, enroll a new recovery method and create a new
administrator. The OS slots, ESP, firmware trust and unrelated TPM keys
stay in place. This procedure does not securely erase the device or repair
a compromised ESP. The machine ID and default hostname remain tied to
firmware.
