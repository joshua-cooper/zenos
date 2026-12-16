# How the image boots and updates

The design follows [Fitting Everything Together](https://0pointer.net/blog/fitting-everything-together.html),
[ParticleOS](https://github.com/systemd/particleos/tree/8d0da8c632b9b7894fb3f83f7983bc047b8dcccf)
and [GNOME OS](https://gitlab.gnome.org/GNOME/gnome-build-meta/-/tree/fae3e8fcaa139b3aeea77a3a60a3d82258af041c).
It uses [systemd 262.2](https://github.com/systemd/systemd/releases/tag/v262.2)
and Linux 7.3.8 from the pinned `nixos-unstable` revision. The supported profile is UEFI x86-64
with Secure Boot, a measured boot log, TPM 2.0 and 512-byte logical sectors.

## What gets written when

| Phase | Inputs | Output |
| --- | --- | --- |
| [Nix build](../lib/payload.nix) | System closure, kernel, initrd | Compressed EROFS, dm-verity tree, root hash, unsigned boot pieces |
| [Offline signing](../lib/sign.nix) | Payload and private keys | Joined signature, split partitions, signed UKI and boot manager, signed manifest, optional USB image |
| [USB installation](../lib/installer.nix) | Signed installer, verified USB partitions, unused disk | New ESP, populated A and empty B |
| [Assembly](../lib/layout.nix) | Verified release and public certificate | New GPT, ESP, populated A and empty B |
| [Live Linux installation](../lib/assemble.nix) | Verified release, public certificate, unused disk | Same layout with room for machine state |
| [Initrd](../lib/state.nix) | Verified OS, TPM, free disk space | Encrypted `/var` and swap, home pool, local identity |
| [Update](../lib/updates.nix) | Verified newer release | Inactive slot and counted boot entry, then a TPM policy commit |

The [payload](../lib/payload.nix) joins two Nix outputs. The partition
build makes the filesystem and verity tree. The boot build consumes the
root hash, so initrd-only changes can reuse the entire filesystem.
Build-time repart has just one data/hash/signature group. It defers the
signature until `systemd-repart --join-signature` can run offline. The kernel
command line is constructed with the actual root hash before the UKI is
signed. The Nix build never receives the private keys. Machine-specific
randomness is generated during assembly or provisioning.

The optional USB image has a 260 MiB ESP with an installer UKI at the
UEFI fallback path. Its other partitions hold just one compact release.
The installer UKI carries the signed target EFI files, signature partition,
its own initrd and public trust material. It shares the host kernel, early microcode
and verity checks. It has no PCR 11 signature authorizing state unlock.
The EFI partition also carries the public certificate and enrollment
instructions. Neither is a trust anchor. Before disk selection the installer
compares the exact DER certificate from the signed UKI with the copy on FAT
and an entry exported from firmware db. An optional
[firmware reference](operations.md#optional-firmware-reference) checks
what enrollment preserved. It is signed into the installer only. The
installer service sees EFI variables read-only.

An explicit [repart layout](../lib/layout.nix) uses
[`CopyBlocks=auto`](https://www.freedesktop.org/software/systemd/man/262/repart.d.html)
to copy the authenticated release from the boot disk. It verifies the
source before disk selection. Before asking to erase a disk, the USB
installer checks for an active SHA-256 bank, verifies
[TPM command support](https://www.freedesktop.org/software/systemd/man/262/systemd-pcrlock.html#is-supported)
including `PolicyAuthorizeNV`, and runs
[`systemd-pcrlock predict`](https://www.freedesktop.org/software/systemd/man/262/systemd-pcrlock.html)
against the measured installer. It uses the [same strict checks](../lib/pcrlock.nix)
as the installed OS without allocating a policy index. This cannot guarantee
the installed boot path will measure correctly or the TPM will have enough
free NV space for provisioning.

Both installers [read the target back](../lib/target.sh)
after writing. They compare every boot file and the signature partition
with trusted copies and verify the data and tree against the signed hash.
No installation code runs during ordinary boots.

### Laptop layout

| Partition | Allocation | Contents |
| --- | --- | --- |
| ESP | 1 GiB | FAT, systemd-boot, UKIs and PCR policy metadata |
| A and B, each | 12 GiB + 192 MiB + 16 KiB | EROFS `/usr`, verity tree, CMS signature |
| Swap | 128 GiB including LUKS metadata | Key stored only on encrypted `/var` after provisioning |
| `/var` | Weight 1, minimum 14 GiB + 192 MiB | LUKS2 with Btrfs, including system Flatpaks and machines |
| Home pool | Weight 2, minimum 1 GiB | Btrfs holding individually LUKS-encrypted homed images |

The two weights apply to remaining capacity at provisioning. A larger
`slotGiB` reserves more space in both slots, including 16 MiB per GiB for
the tree. The minimum for `/var` also covers one staged slot and
2 GiB of headroom for EFI files, metadata and state. Leave additional
room for installed applications. A release that exceeds its slot fails to build. Increasing these
sizes on an existing installation requires planning a migration.

Only swap, `/var` and `/home` have initrd repart definitions. Before deciding
to provision, the initrd [waits for udev](https://www.freedesktop.org/software/systemd/man/262/udevadm.html)
to finish processing the partitions on the ESP's disk. Repart runs on
boot, including for reset. The installer can put a decimal GiB count in
`loader/swap-gib` on the ESP. This untrusted hint can only size a new
partition. Existing swap takes precedence. The hint survives factory reset.
Before allocating a new TPM policy index, [the preparation step](../lib/provision.nix)
validates the hint and asks [repart for a dry run](https://www.freedesktop.org/software/systemd/man/262/systemd-repart.html).
This catches an impossible first-boot layout before using TPM space.
Only newly formatted volumes consume the generated key material.
The outer `/home` is deliberately unencrypted and
mounted `nodev,nosuid,noexec`. Home image names, sizes and allocation remain
visible. Each active user gets a separate executable mount. Protect data
inside a homed home, never loose in the pool.

## Boot trust

1. Firmware verifies systemd-boot and the UKI with the enrolled db key.
   The UKI contains its own kernel, initrd, command line, OS metadata, PCR
   authorization and trust anchors. Kernel lockdown and signed modules
   are required. Nixpkgs rebuilds the kernel image with the module keys.
   [Disabling kexec](https://docs.kernel.org/admin-guide/sysctl/kernel.html#kexec-load-disabled)
   keeps kernel replacement on the firmware boot path.
2. [Dissection](https://www.freedesktop.org/software/systemd/man/262/systemd-gpt-auto-generator.html)
   uses `mount.usr=dissect` with a temporary root (`root=tmpfs`). A signed image policy, label
   filter and `rd.usrhash` select the right release even with two complete
   slots. The root hash determines the data and hash partition UUIDs.
3. [The initrd](../lib/verity.nix) checks Secure Boot and measured boot,
   verifies the discovered CMS against the exact release certificate and
   root hash, and restricts the dedicated Linux `.dm-verity` keyring.
   [systemd 262 retries unsigned activation](https://github.com/systemd/systemd/blob/v262.2/src/veritysetup/veritysetup.c#L419-L439)
   on failure. Mandatory [kernel signature verification](https://github.com/torvalds/linux/blob/v7.3/drivers/md/dm-verity-verify-sig.c)
   prevents that fallback. dm-verity checks blocks as they are read.
4. Repart and state unlock depend on the verified `/usr` mount. The signed
   configuration selects encrypted `/var` and swap. A random swap key in `/var`
   allows one disk recovery method for both. The home password is independent.
5. [The initrd](../lib/init.nix) uses
   [`systemd.mount-extra=`](https://www.freedesktop.org/software/systemd/man/262/systemd-fstab-generator.html)
   for `/var`, read-only binds of `/usr/nix` and `/usr/etc` at `/nix` and
   `/etc`, and the password lock. `x-initrd.mount` generates matching units
   in both stages. The initrd switches directly to systemd. Sysusers creates
   system accounts on encrypted state. No filesystem table, activation
   scripts, overlay mount, runtime Nix daemon or store database are needed.

### Firmware and kernel modules

The signer uses the Secure Boot key to sign a Linux
[Integrity Policy Enforcement](https://docs.kernel.org/admin-guide/LSM/ipe.html)
policy containing the exact `/usr` hash. Both initrds require the kernel
to accept this policy before using the image. Early drivers and firmware
come from the signed initrd. Immediately before the switch to the host,
the initrd activates the policy. Subsequent kernel module and firmware
loads must come from that verified filesystem, even if another copy has
a valid module signature. This requires IPE with dm-verity support and
the UEFI platform keyring.

This policy leaves userspace execution alone. A global executable allowlist
such as [`RestrictFileSystemAccess=exec`](https://www.freedesktop.org/software/systemd/man/262/systemd-system.conf.html)
would also block Flatpak applications on writable storage, development
containers and just-in-time compilation. A privileged administrator can
turn off IPE enforcement.

The kernel runs in integrity lockdown. In confidentiality mode the kernel
blocks BPF helpers needed by [systemd-nsresourced](https://www.freedesktop.org/software/systemd/man/262/systemd-nsresourced.service.html)
to restrict managed user namespaces. The smoke test asks for a real
mapping because the daemon can start with that interface disabled.

### Laptop privileges

[run0](https://www.freedesktop.org/software/systemd/man/262/run0.html)
starts a separate transient service for each administrative command. The
[polkit rule](../os/security.nix) requires fresh administrator approval
for `org.freedesktop.systemd1.manage-units`. Otherwise a GNOME session can
[reuse the authorization](https://polkit.pages.freedesktop.org/polkit/polkit.8.html)
for a different command.

The profile keeps privileged helpers for FUSE, GNOME Keyring, GVfs
administration and PAM. Homed manages users, UDisks mounts removable
media and nsresourced allocates user namespaces. The image omits the
privileged wrappers for traditional account, group and mount commands.

### Crash reports

The [laptop profile](../os/security.nix) disables system-wide core dumps.
A crash can otherwise leave decrypted application memory in `/var` after
homed closes the user's home. Even the [journal entry](https://www.freedesktop.org/software/systemd/man/262/systemd-coredump.html)
can include the process environment. The profile disables the collector
and sets the [kernel pattern](https://man7.org/linux/man-pages/man5/core.5.html)
to empty with `core_uses_pid=0` so the kernel also skips local core files.
Applications can still keep their own logs and crash reports.

## Contents of /usr

[The manifest](../lib/usr.nix) selects the system packages, kernel modules,
firmware and enabled `environment.etc` entries. These determine the runtime
closure. Give each enabled entry a unique, normalized target relative to
`/etc`. Duplicate targets fail evaluation.
[The archive builder](../lib/usr.py) streams that closure into
EROFS once. It uses the executable bit preserved by the
[Nix archive format](https://nix.dev/manual/nix/2.36/protocols/nix-archive/)
and hard-links files with identical contents and permissions. This makes
the result independent of [store optimisation](https://nix.dev/manual/nix/2.36/command-ref/new-cli/nix3-store-optimise).
Regular files in `bin`, `sbin`, `lib`, `share` and `etc` can share the
store inode. An explicit mode such as `0440` gets its own inode. The
original store file remains readable. Keep secrets out of the image.
All files in the image are root-owned. [EROFS](https://docs.kernel.org/filesystems/erofs.html)
uses Zstandard level 6, up to 16 KiB per compressed cluster, and packs
small file tails into metadata. The cluster size limits the extra data
read on random access while keeping full-image updates compact.

The builder preserves links with a purpose, including systemd unit aliases,
masks and references to runtime state. The original store paths stay
available for ELF interpreters, libraries and scripts. Tmpfiles provides
the compatibility paths under `/run/current-system` and `/run/booted-system`.

[`systemd.machine_id=firmware`](https://www.freedesktop.org/software/systemd/man/262/machine-id.html)
uses the firmware product UUID on this platform. Both initrds compare
the ID with the SMBIOS UUID to catch a
[fallback to a random ID](https://github.com/systemd/systemd/blob/v262.2/src/shared/machine-id-setup.c#L110-L132).
PID 1 mounts the ID over an empty `/etc/machine-id`.
Repart takes that same ID as its seed so the
partition UUID for `/var` matches the
[Discoverable Partitions Specification](https://uapi-group.org/specifications/specs/discoverable_partitions_specification/).
Discovery skips a `/var` that belongs to a different machine. Treat the machine
ID as private. The laptop sets `DEFAULT_HOSTNAME=zenos-$-????`
and pins systemd's word list. The visible hostname is stable across updates
and factory reset on the same firmware identity. A motherboard replacement
can change it. Cloned VMs need unique SMBIOS UUIDs.

## TPM and update protocol

[Enrollment for /var](../lib/policy.nix) combines three restrictions. See the
[systemd PCR assignments](https://systemd.io/TPM2_PCR_MEASUREMENTS/) and
[cryptenroll](https://www.freedesktop.org/software/systemd/man/262/systemd-cryptenroll.html).

| Restriction | Purpose |
| --- | --- |
| Direct SHA-256 PCRs 7, 12 and 13 | Bind to Secure Boot policy, kernel configuration and system extensions |
| Signed PCR 11, `initrd` policy reference | Authorize the UKI at `enter-initrd`, before the OS advances the boot phase |
| Strict [pcrlock](https://www.freedesktop.org/software/systemd/man/262/systemd-pcrlock.html) on 7, 11, 12 and 13 | Limit authorized boot measurements using policy stored in TPM NV |

PCR 0 and 2 change with firmware and option ROMs. They are outside this
policy. There is no shim or MOK dependency. The system also measures boot
phases, machine identity, `/var` filesystem identity, hardware, verity, unlock
and logins. Later measurements can aid inspection and attestation. They
cannot gate an unlock that already happened.

The initrd creates a new policy when it provisions state. Repart saves
the original in encrypted `/var/lib/systemd/pcrlock.json`. The ESP carries
a copy at `loader/pcrlock.json` for use before unlock. This keeps it out
of the stub's credential directory so updates do not change PCR 12. The
policy digest in the TPM's nonvolatile memory (NV) controls unlock.
Updates compare the ESP and runtime copies with the original before
changing the policy. Provisioning, updates and resealing first write a
1 MiB staging file in the same ESP directory. This catches a full ESP
or an unusable path before changing TPM state. A rename publishes the
new copy. The initrd ignores oversized copies, applying the same
[size limit as a systemd credential](https://github.com/systemd/systemd/blob/v262.2/src/shared/creds-util.h#L12).

The [UKI measurements](https://www.freedesktop.org/software/systemd/man/262/systemd-stub.html#TPM%20PCR%20Notes)
can still match after loss of the EFI signature. Before changing the policy
for an update or resealing, the system checks the installed UKI and both
boot manager copies against the certificate in the running UKI.

1. [image-update](../lib/update.sh) authenticates the manifest and checks
   the image ID and version before fetching an update. It stages only files
   from that verified list and checks their digests, PCR key and EFI
   signatures. It allows the current and candidate UKIs in the TPM policy.
2. [sysupdate](https://www.freedesktop.org/software/systemd/man/262/systemd-sysupdate.html)
   protects the running `IMAGE_VERSION` with `%A`. It clears the inactive
   slot, including partial or exhausted transfers, installs the signature,
   tree and filesystem and publishes the UKI last. The new boot has three
   tries.
3. On the laptop, the [boot health check](https://systemd.io/AUTOMATIC_BOOT_ASSESSMENT/)
   waits for GNOME Shell in the GDM greeter to report readiness. Reaching
   `graphical.target` alone only confirms the display manager started.
   After the system unit check, each counted boot checks the EFI signatures
   using the [UKI path reported by the stub](https://www.freedesktop.org/software/systemd/man/262/bootctl.html#--print-stub-path).
   It then [verifies the entire data area](https://man7.org/linux/man-pages/man8/veritysetup.8.html)
   against the root hash from its UKI. This covers blocks startup never
   reads. An encrypted marker records a pending commit before systemd
   renames the boot entry.
4. `image-commit.service` checks the
   [entry status](https://www.freedesktop.org/software/systemd/man/262/systemd-bless-boot.service.html).
   It narrows the TPM policy to the booted UKI and updates the boot manager
   only after successful blessing. A later uncounted boot repeats the
   full scan before finishing an interrupted commit. Ordinary boots keep
   on-demand verity checks.

Replacing a TPM slot leaves older LUKS headers usable with their original
policy. `image-reseal` keeps both policies in encrypted state until it
has enrolled the new slot, published the new policy and retired the
previous NV index. Updates and reset wait for this to finish. A retry
reuses the staged index. If retirement reports an error, the command
checks the [TPM's list of NV indices](https://tpm2-tools.readthedocs.io/en/latest/man/tpm2_getcap.1/)
in case removal succeeded just before an interruption. It requires the
new index to be present and the old one absent. A different storage root
key indicates a different TPM or a TPM clear. In that case it skips
retirement. Protect the previous TPM and matching backups separately.

The running system's [factory reset](https://systemd.io/FACTORY_RESET/)
retires the installation's policy when the reset request is pending and
the system is about to reboot. Clearing the whole TPM is disabled so
other software can retain its keys. Each removal attempt uses a copy
because [pcrlock deletes the policy file even on a TPM error](https://github.com/systemd/systemd/blob/v262.2/src/pcrlock/pcrlock.c#L4182-L4207).
After three failed attempts the service stops and tries to cancel the
EFI request. A reset triggered outside the running system bypasses this
retirement step.

## Boundaries and next steps

- Rollback protection applies to **automatic access to existing encrypted
  state after commit**. Firmware can boot older signed code. A recovery key
  holder can unlock state, and an attacker can wipe a disk. A power loss
  between the TPM NV write and the ESP write may require recovery.
- Writable state, firmware, enrolled authorities, the signing station and
  administrators are trusted. LUKS protects confidentiality. dm-verity
  covers the system image. It does not authenticate writable data, Flatpaks
  or container downloads. The boot health check cannot prove a desktop is
  usable on every device.
- The host uses a stock, signed-module kernel plus the hardware layer.
  [Lockdown](https://github.com/torvalds/linux/blob/v7.3/kernel/power/hibernate.c)
  blocks hibernation. Revisit signed resume support when the kernel supports
  it under lockdown. Encrypted swap alone is insufficient.
- Validate firmware enrollment, suspend, graphics, peripherals, updates
  and recovery on a spare target. Native `/usr` paths require rebuilding
  the package set. Today the read-only bind keeps all references intact.

### SELinux migration

SELinux is off. The kernel supports it and EROFS security attributes.
Both systemd builds currently report `-SELINUX`.

1. Enable [SELinux support in systemd](https://github.com/NixOS/nixpkgs/blob/39b5f66b5e5b20ccd09f8bb68dfb44126068fe94/pkgs/os-specific/linux/systemd/default.nix#L52)
   in the host and initrd. Include `selinux` in the LSM list and load
   policy from the signed boot chain, initially in permissive mode.
2. Label the initrd and [archive](../lib/usr.py) before signing. Resolve
   labels for the actual executable paths, including `/nix/store`. Bind
   mounts at `/etc` and `/nix` expose the same inodes as their `/usr` sources.
   Include the label in the deduplication key. Two paths that need
   different labels must have separate inodes.
3. In an erofs-utils 1.9.4 test, `--file-contexts` labeled a directory
   build but left the same tar input unlabeled. Explicit
   [PAX attributes](https://github.com/erofs/erofs-utils/blob/v1.9.4/lib/tar.c#L618-L630)
   (`SCHILY.xattr.security.selinux`) survived tar import. Verify the labels
   on the finished filesystem, including aliases and hard links.
4. Label new state and unlocked homes. Test GNOME, homed, Flatpak and
   nspawn, then exercise factory reset and both directions of an A/B
   update. Both policies must understand the labels on shared writable
   state before switching to enforcing mode.
