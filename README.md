# ZenOS

Experimental image-based NixOS for x86-64 UEFI. Use a disposable VM. There is
no recovery enrollment yet. A lost TPM or changed Secure Boot policy can make
the encrypted state inaccessible.

## Try it

With Nix flakes, KVM and a writable directory on a filesystem with several
GiB free, run the following from this checkout.

```sh
nix run .#smoke -- "$HOME/zenos-test"
```

Use a fresh directory. The test creates disposable private keys, firmware
variables, TPM state, a sparse disk and serial logs there. Keep it outside
the flake. Never enroll the VM keys in a real machine.

## Build

```sh
nix build                 # Framework EROFS and verity payload
nix build .#signLaptop -o signer
nix build .#assembleLaptop -o assembler
```

The signing executable and its Nix closure can travel to an offline host.
Supply an external directory with PEM files `db.key`, `db.crt`, `pcr.key`,
`verity.key` and `verity.crt`. The boot certificate must be trusted by the
target firmware. No private key belongs in a Nix argument, derivation or
source tree.

```sh
signer/bin/sign-release /path/to/keys /path/to/new-release
assembler/bin/assemble /path/to/new-release /path/to/new-disk.raw
```

Use a trusted release directory. Assembly currently assumes a 512-byte
logical sector and creates a file sized for the ESP and both OS slots.
An installation needs additional disk capacity for persistent partitions.
The Framework profile allocates 128 GiB to the encrypted swap partition.
LUKS metadata consumes some of that space.

## Architecture

The design follows [Fitting Everything Together](https://0pointer.net/blog/fitting-everything-together.html).
Compare [ParticleOS](https://github.com/systemd/particleos/tree/8d0da8c632b9b7894fb3f83f7983bc047b8dcccf)
and the [GNOME OS build](https://gitlab.gnome.org/GNOME/gnome-build-meta/-/tree/fae3e8fcaa139b3aeea77a3a60a3d82258af041c).
GNOME OS 51 uses paired data and hash slots. ParticleOS adds a signature
partition and uses full image dissection. ZenOS selects one complete set by
release label and pins the root hash in the UKI.

| Phase | Responsibility |
| --- | --- |
| Nix | Build a NixOS closure, pack it into EROFS, generate the verity tree and defer signing. |
| Offline signer | Join the CMS signature, split update artifacts, sign the PCR policy, UKI and boot manager. |
| Image assembly | Create an ESP, populate slot A and reserve slot B with matching capacities. |
| Initrd | Discover and verify usr, create missing state partitions, unlock root and swap, bind the store and switch root. |
| Running system | Use encrypted Btrfs for root including var. Keep home separate so homed can encrypt each user independently. |

The library entry point is [lib/default.nix](lib/default.nix). It takes an
image ID, a numeric release version and NixOS modules, with optional
`swapGiB` and `slotGiB`. The [flake](flake.nix) shows both machine profiles.
Use a new version for every release.

### Trust and recovery

The [systemd 262.2 verity helper](https://github.com/systemd/systemd/blob/v262.2/src/veritysetup/veritysetup.c#L419-L439)
can retry without a kernel-verified signature. The initrd therefore verifies
the detached CMS signature against the UKI's exact certificate and hash
before activating dm-verity. The kernel checks data blocks on access.

The TPM policy combines PCR 7 with signed PCR 11 measurements during
early boot. See [systemd's PCR assignments](https://systemd.io/TPM2_PCR_MEASUREMENTS/).
Reusing a PCR signing key permits updates. It also permits old signed
images. Boot counting and protecting the running sysupdate version do
not provide cryptographic rollback protection.

### Remaining gates

- Verify updates, boot counting and interrupted transfers across both slots.
- Test reset with disposable user data, including homed enrollment.
- Design recovery and anti-rollback together before changing TPM policies.
- Verify GDM, homed, Flatpak, firmware updates and suspend on the Framework.
- Test authenticated hibernation under lockdown. Swap capacity alone cannot establish resume support.
- Evaluate SELinux labeling and policy for the immutable closure and mutable state.
