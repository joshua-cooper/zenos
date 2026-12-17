# Two independent YubiKey signers

Each device has its own three RSA signing keys and matching certificates
in PIV slots 82 (Secure Boot), 83 (verity and manifests) and 84 (PCR
policies). Use separate keys with touch required. The commands below
assume both devices are already provisioned. They never reset a device.

Build from a clean checkout. Keep output and token metadata outside it.
Use a trusted Linux signing host with pcscd, a private terminal and enough
disk space for the release, temporary files and installer. The host can
ask the token to sign arbitrary data while it has your PIN and touches.

```sh
umask 077
signer=$(nix build --no-link --print-out-paths 'path:.#yubikey')/bin/sign-yubikey
work=$(mktemp -d "$HOME/zenos-sign.XXXXXXXX")
bash lib/firmware-id.sh > "$work/firmware-id"   # on the laptop before enrollment
cd "$work"
"$signer" --export "$primarySerial" primary
"$signer" --export "$backupSerial" backup
# Disconnect the backup. Compare both exports with your provisioning records.
mkdir tmp
export TMPDIR=$PWD/tmp
"$signer" --alternate backup primary release usb.raw "$(cat firmware-id)"
```

Enter the primary PIV PIN at the terminal and touch the primary each
time it flashes. The PIN is shared between signing processes through a
private temporary file in /dev/shm. The exported directories contain
public material and token identifiers. Both can be regenerated as long as
the cards and their certificates survive. Keep the devices apart.

Record both certificate SHA-256 hashes independently. Follow the
[card instructions](rollout.md#write-the-card-once), checking and appending
both certificates. Keep the disk recovery secret separately from both
signers. Neither device substitutes for that secret.

## Sign a routine update on ZenOS

The Framework profile imports [signing.nix](../os/signing.nix). Omit that
module to build a system without the host signer and its PC/SC service.
Use the Nix signer above to bootstrap the first release with this module,
create installation media or change signing identities.

After increasing the image version, build the portable update in Fedora.
Keep a GC root outside the checkout until the transfer finishes.

```sh
nix build 'path:.#update' -o "$HOME/unsigned" --print-out-paths
```

On ZenOS, set `payload` to the printed store path inside the container.
Copy into a new directory. Only sign a build you trust. The signer checks
the release metadata and uses its own partition definitions and IPE policy,
but the kernel, initrd, command line and OS contents come from the builder.

```sh
umask 077
work=$(mktemp -d /var/tmp/zenos.XXXXXXXX)
run0 machinectl copy-from dev "$payload" "$work/unsigned"
```

Disconnect from the network and connect only the current signing token.
In a private terminal as your regular user, run

```sh
image-sign "$work/unsigned" "$work/release"
image-update --check "$work/release"
```

Check the version and verity root before entering the PIN. Touch the key
when it flashes. PC/SC starts on socket access and exits when idle. The
signer matches the certificates and PCR key against `/run/image`, preserves
the alternate identity and refuses a signer switch. Allow space in
`/var/tmp` for the private snapshot, working copy and split release.
Follow the [update precautions](operations.md#update) before installing.

## Updates and loss of a signer

For a higher image version rebuild the signer and run
`"$signer" --alternate backup primary next`. The alternate directory
needs only db.crt, verity.crt and pcr.pem. Copies of the running signer's
public files are in /run/image and the other signer's in /run/image/alternate.
Preserve these files before making changes. Only the signing device needs
to be connected. Use the normal image-update command for regular updates.

If the primary is lost, export the backup and recover the primary public
files from the installed system. Sign with
`"$signer" --alternate primary backup next`. On the installed system run

```sh
image-update --check --alternate /path/to/next
run0 image-update --alternate /path/to/next
```

Verify the disk recovery passphrase when prompted. Reboot and use the
same passphrase to unlock the disk. The old TPM policy can prevent
image-commit.service from completing on this boot. Run
`run0 image-reseal`, then power off and cold boot. Verify automatic
unlock, check `systemctl --failed` and confirm the pending directory for
the new version under /var/lib/image-pending is gone.

Switching signers leaves the old keys trusted. A stolen signer requires
a separate revocation and replacement plan. Do not remove firmware trust
while the installed boot manager or recovery media still depends on it.
