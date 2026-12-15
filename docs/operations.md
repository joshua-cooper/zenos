# Release and recovery

Use a trusted x86-64 Linux builder with flakes enabled. Run the
[VM tests](validation.md) first. Keep keys, build links, release directories
and VM state separate. Never put private keys or real user data in this
checkout, Nix expressions, build arguments or the store.

## Prepare the signing station once

Use an offline machine with protected storage and a separate encrypted
backup. The signer takes PEM files. The commands below use systemd 262's
[ukify](https://www.freedesktop.org/software/systemd/man/262/ukify.html)
and OpenSSL 3. The files are unencrypted inside that storage. Use a private
temporary directory on the same encrypted volume if needed.

```sh
umask 077
mkdir -m 700 /secure/keys
cd /secure/keys
ukify genkey --config=/dev/null --secureboot-certificate-validity=3650 \
  --secureboot-certificate-common-name="ZenOS Secure Boot" \
  --secureboot-private-key=db.key --secureboot-certificate=db.crt \
  --pcr-private-key=pcr.key --pcr-public-key=pcr.pem
openssl req -quiet -newkey rsa:3072 -noenc -x509 -sha256 -days 3650 \
  -subj "/CN=ZenOS release" -addext "basicConstraints=critical,CA:FALSE" \
  -addext "keyUsage=critical,digitalSignature" -keyout verity.key -out verity.crt
openssl x509 -in db.crt -outform DER -out db.cer
openssl x509 -in db.crt -noout -fingerprint -sha256
openssl x509 -in verity.crt -noout -fingerprint -sha256
```

| Private key | Purpose | Public material |
| --- | --- | --- |
| `db.key` | Sign systemd-boot and UKIs | `db.crt`, or `db.cer` in DER form for firmware |
| `pcr.key` | Authorize the measured initrd phase | `pcr.pem` |
| `verity.key` | Sign the root hash and release checksums | `verity.crt`, also needed by the installer |

Archive the public fingerprints independently. Reuse the same keys for
updates. Key rotation needs a migration plan, including recovery and firmware
access. Never enroll a VM test key in real firmware.

## Build and sign

Set a new, increasing version in [flake.nix](../flake.nix) for each release.
Keep the image ID, slot sizes and `system.stateVersion` stable.
Record the Git revision and the signer store path. Do this in a clean tree.

```sh
nix build
nix build .#sign -o signer
readlink signer
```

The signing closure includes the unsigned filesystem, tree, boot components
and tools. For a separate station, transfer that closure as described below.
Run the signer on the offline machine, passing a **new** output directory.

```sh
"$path/bin/sign-release" /secure/keys /out/zenos-1
```

Here `path` is the authenticated store path from `readlink signer`. A trusted
offline builder can run `result/bin/sign-release` directly. On failure use a
fresh destination. Publish the **contents** of the output directory together,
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
`path`. With a trusted Nix user and an isolated store, import and
[verify the entire closure](https://nix.dev/manual/nix/latest/command-ref/new-cli/nix3-store-verify).
Stop on any verification error.

```sh
pub=$(cat /trusted/builder.pub)
nix copy --trusted-public-keys "$pub" --from file:///mnt/usb/cache "$path"
nix store verify --recursive --sigs-needed 1 --trusted-public-keys "$pub" "$path"
```

## Install

**Installing erases a whole disk.** Back up all data, test restoration and
keep an independently bootable rescue system. Use a trusted live Linux
environment with Nix and a matching build of `.#install`. The install tool
does not need access to signing keys. Build or copy it before disconnecting
from the network.

1. Ensure UEFI Secure Boot in user mode and TPM 2.0 with a SHA-256 bank are
   available. Add the public `db.crt` to the firmware **db** using a supported
   owner enrollment method. Check the fingerprint. Preserve PK, KEK, dbx,
   existing trust needed for recovery and a way to restore the firmware
   settings. This project does not write firmware keys. If the firmware
   cannot add the certificate safely, stop here.
2. Verify the backups and identify the target by model, serial and stable
   path. Unmount all its partitions and deactivate swap and other users of
   the disk. Keep the live system and the release on separate storage.
3. Use a whole disk with 512-byte logical sectors. For the laptop profile
   allow at least 156 GiB total, preferably much more for apps and homes.
   Provide working space for staging and a sparse disk image, for example
   on an external filesystem with 35 GiB free.

```sh
nix build .#install -o result-install
lsblk -o NAME,MODEL,SERIAL,SIZE,TYPE,LOG-SEC,FSTYPE,MOUNTPOINTS
sudo env TMPDIR=/mnt/scratch result-install/bin/install-image \
  /trusted/verity.crt /mnt/releases/zenos-1 /dev/disk/by-id/REPLACE-ME
```

Check the resolved disk in the prompt before entering the exact `ERASE`
confirmation. Repartitioning is destructive and can fail partway through.
The installer leaves free space for the first verified boot to provision.
It installs the removable-media boot path `EFI/BOOT/BOOTX64.EFI`. Choose
the new disk in the UEFI boot menu. Some firmware needs an explicit boot
entry for `EFI/systemd/systemd-bootx64.efi`.

The Framework default is 128 GiB of swap. Append a fourth positional
argument to `install-image` or `assemble` to set a different whole number of
GiB for this disk. For example, append `32` for 32 GiB. The initrd sizes
the new encrypted partition on first boot. Changing the provisioning hint
later cannot resize an existing partition.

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
The initrd creates root, home and swap and enrolls the TPM.

- **Enroll an additional disk recovery method immediately.** Choose the
  generated recovery key and record it securely off-device, or use a long,
  unique disk passphrase. Confirm successful enrollment before continuing.
  The password checker only advises. Skipping this step can make recovery
  impossible after a TPM or firmware change.
- Create the first homed user in the console wizard. This user belongs to
  `wheel`. The user password unlocks a separate encrypted home. The disk
  recovery key alone cannot recover it. Keep a separate backup.
- After signing into GNOME, inspect the slots and boot state, then test a
  cold boot before relying on the machine.

```sh
sudo systemd-cryptenroll /dev/disk/by-designator/root-luks
sudo bootctl status
sudo veritysetup status usr
systemctl --failed
swapon --show
```

See [desktop use](desktop.md) for apps and containers.

## Update

Run from the installed OS with a complete release directory or an HTTPS
base URL containing the same files. The source can be untrusted. Protect
the installed trust anchors and the running system. Leave room in `/var/tmp`
for the entire release. Keep the disk recovery method available.

```sh
sudo image-update /mnt/releases/zenos-2
systemctl reboot
```

After boot check the selected release, failed units and the commit.

```sh
grep '^IMAGE_' /etc/os-release
sudo bootctl list
systemctl --failed
sudo journalctl -b -u systemd-bless-boot.service -u image-commit.service
```

The new entry starts with three tries. Failed starts consume tries on
subsequent boots. An initrd error may require a manual restart. Once the
attempts run out, systemd-boot can select the previous working version.
From there, repair with a complete release. After the new boot is blessed
and the TPM policy committed, the previous version loses automatic unlock.
A deferred commit is retried on a later boot. Resolve failed units first.
Do not use `systemd-sysupdate` directly, as that bypasses verification and
the policy transition in `image-update`.

## Recover TPM unlock

Unexpected recovery prompts may indicate tampering. Check the firmware
trust settings and the expected signed boot path before entering a secret.
After a known TPM replacement or policy change, unlock with the recovery
method, sign in to the current trusted release and run the following.

```sh
sudo image-reseal
sudo systemd-cryptenroll /dev/disk/by-designator/root-luks
```

Supply the disk recovery secret when asked by cryptenroll. Check for both
a TPM slot and a recovery slot. Reboot and verify automatic unlock. Resealing
replaces TPM slots. It cannot recover a missing disk key or a lost home
password. Keep backups even with a recovery method.

## Factory reset

**This destroys local state, including user homes, installed apps, containers
and disk recovery slots.** Back up first. From the running trusted OS, request
a [factory reset](https://www.freedesktop.org/software/systemd/man/262/systemd-factory-reset.html)
and reboot.

```sh
sudo systemctl start systemd-factory-reset-request.service
systemctl reboot
```

The next boot reprovisions state. Enroll a new recovery method and create a
new administrator. This leaves the OS slots, ESP and firmware trust in place.
It does not securely erase the device or repair a compromised ESP. The
machine ID and default hostname remain tied to firmware.
