# ZenOS

ZenOS builds an x86-64 UEFI appliance with NixOS. One signed release carries a
unified kernel image (UKI), a boot manager, a read-only EROFS filesystem for
`/usr`, a dm-verity tree and a detached signature. The Nix store lives in
`/usr/nix`. The installed system has no Nix daemon or activation step.

The root is temporary. Persistent system state lives on TPM-encrypted
`/var`. The [Framework profile](flake.nix) adds GNOME, Flatpak, systemd-homed and
128 GiB of encrypted swap. The [image builder](lib/default.nix) is independent
of that profile.

**Hardware status** — The install, update, rollback and reset paths have been
tested in KVM with OVMF and a software TPM. A real Framework installation still
needs firmware trust setup and hardware validation. Treat it as experimental.
Kernel lockdown prevents hibernation on this build.

For a direct install on the Framework's internal SSD, follow the
[one-card rollout plan](docs/rollout.md) before changing firmware or erasing a disk.
For hardware signing, see [two independent YubiKey signers](docs/yubikey.md).

## Try it without touching a disk

On an x86-64 Linux host with Nix flakes, KVM access and a graphical session,
choose a new directory outside the checkout.

```sh
nix run .#vm -- "$HOME/zenos-vm"
```

This boots the Framework image in a VM with its own Secure Boot keys, virtual
TPM, firmware variables and sparse 200 GiB NVMe disk. Reuse the same directory
to boot the same installation. On first boot, enroll a recovery method and
create an administrator. Install apps from Flathub in GNOME Software.
Use a new VM directory if you tried the earlier encrypted-root prototype.
The switch to a separate `/var` requires a fresh installation.

To try the [USB installer](docs/validation.md#gnome-and-recovery), start
with `nix run .#vm -- --usb "$HOME/zenos-usb-vm"`. Enter **CHECK** at the
destination prompt for a test without selecting a disk. Run with `--usb`
again to install. After installation, omit `--usb` to boot that VM.

For the headless integration suite use a separate, **new** directory.

```sh
nix run .#smoke -- "$HOME/zenos-test"
```

The suite boots a signed USB installer, installs to a virtual disk,
breaks an update, checks automatic fallback and repair, replays a
pre-update disk against the updated TPM,
reuses a slot and resets the machine. It also boots a volatile container from
the host OS. The test creates private keys that must never be used on hardware.

## Build a release and USB installer

```sh
nix build
result/bin/sign-release /secure/keys /out/zenos-1 /out/zenos-1-usb.raw
```

Run the second command on a trusted offline machine after
[generating and backing up the keys](docs/operations.md#prepare-the-signing-station-once).
It makes the update files and a bootable USB image. Omit the last argument
for an update alone. The installer runs without a network or a Nix installation.
Read the [disk and firmware requirements](docs/operations.md#install)
before writing any media.

The result contains `sign-release`, `assemble` and `install-image`. Each is also
available on its own as `.#sign`, `.#assemble` and `.#install`. Build
`.#default.payload` to inspect the unsigned inputs.

- [Sign, install, update and recover](docs/operations.md)
- [Use GNOME, Flatpak and containers](docs/desktop.md)
- [Understand the storage layout and trust boundaries](docs/design.md)
- [Reproduce the tests and check hardware](docs/validation.md)

## Build another system

Add this flake as an input named `zenos`. A consumer can pass ordinary NixOS
modules, including its own hardware support. This example uses the library's
default 12 GiB slots and sets 8 GiB of swap.

```nix
packages.x86_64-linux.default = zenos.lib.mkImage {
  id = "example";
  version = "1";
  swapGiB = 8;
  modules = [
    {
      system.stateVersion = "26.11";
      boot.initrd.availableKernelModules = [ "nvme" "usbhid" "xhci_pci" ];
      services.homed.enable = true;
    }
  ];
};
```

This example prompts for a **regular, unprivileged account** at the console.
If setup is interrupted, the prompt returns on the next boot. The
[laptop profile](os/desktop.nix) separately grants the first account
administrator rights and sets a home size. For unattended provisioning
set `services.homed.promptOnFirstBoot = false` and provide a login method.

Use a short lowercase ID starting with a letter. Digits and hyphens are
allowed. Increase the dotted numeric version for every release. The GPT
label `ID_VERSION_verity_sig` has a 36-character limit. Keep `slotGiB` stable
across updates. `swapGiB` sets the default. The installer accepts an optional
size in GiB for a particular disk.

The result is a derivation with `sign`, `assemble`, `install`, `payload` and
`machine` attributes. The latter is the evaluated NixOS system. Copying
[lib/](lib/) and importing it with `import ./lib { inherit nixpkgs; }` gives the
same builder. Use the pinned Nixpkgs revision as the compatibility baseline.
