{
  nixpkgs,
  machine,
  release,
  layout,
  swapGiB,
}:
let
  host = machine.config;
  inherit (machine) pkgs;
  inherit (pkgs) lib;
  firmwareId = pkgs.writeShellScript "firmware-id" (builtins.readFile ./firmware-id.sh);
  hardwareParam =
    param:
    param == "efi=disable_early_pci_dma"
    || lib.any (prefix: lib.hasPrefix prefix param) [
      "console="
      "iommu="
      "iommu."
      "intel_iommu="
      "amd_iommu="
    ];
  install = pkgs.writeShellApplication {
    name = "install-from-usb";
    runtimeEnv = {
      inherit release firmwareId;
      inherit (config.system.build) imagePcrlock;
      defaultSwap = swapGiB;
      minimumMiB = layout.sizes.minimum;
    };
    text = lib.concatMapStrings builtins.readFile [
      ./target.sh
      ./rebind.sh
      ./install-usb.sh
    ];
  };
  # A distinct initrd can install the signed system but cannot unlock
  # existing state. It receives no PCR 11 authorization.
  installer = { config, ... }: {
    imports = [
      ./verity.nix
      ./pcrlock.nix
    ];
    nixpkgs.pkgs = pkgs;
    system.stateVersion = host.system.stateVersion;
    boot = {
      inherit (host.boot) kernelPackages extraModulePackages;
      loader.grub.enable = false;
      kernelParams = [
        "rd.systemd.unit=image-install.service"
        "systemd.show_status=auto"
        "systemd.image_policy=esp=unprotected:usr=signed:=ignore"
        "systemd.image_filter=usr=${release}:usr-verity=${release}_verity:usr-verity-sig=${release}_verity_sig"
      ]
      ++ lib.filter hardwareParam host.boot.kernelParams;

      initrd = {
        # Include the hardware profile's early CPU microcode.
        inherit (host.boot.initrd) prepend;
        supportedFilesystems = [ "erofs" ];
        availableKernelModules = host.boot.initrd.availableKernelModules ++ [
          "loop"
          "usb_storage"
          "uas"
          "xhci_pci"
          "usbhid"
          "sd_mod"
          "nvme"
          "ahci"
        ];
        systemd = {
          root = null;
          emergencyAccess = false;
          # Leave persistent TPM setup to the installed system.
          services.systemd-tpm2-setup-early.enable = false;
          contents."/etc/install.d".source = layout.target;
          initrdBin = with pkgs; [
            coreutils
            util-linux
            dosfstools
            jq
          ];
          extraBin = {
            mcopy = "${pkgs.mtools}/bin/mcopy";
            cmp = "${pkgs.diffutils}/bin/cmp";
            mokutil = "${pkgs.mokutil}/bin/mokutil";
            openssl = "${pkgs.openssl}/bin/openssl";
            systemd-id128 = "${config.boot.initrd.systemd.package}/bin/systemd-id128";
            veritysetup = "${pkgs.cryptsetup}/bin/veritysetup";
            systemd-repart = "${config.boot.initrd.systemd.package}/bin/systemd-repart";
          };
          storePaths = [
            (lib.getExe install)
            firmwareId
            # mkfs.fat uses code page 850 for volume labels.
            "${pkgs.glibc}/lib/gconv/IBM850.so"
            "${pkgs.glibc}/lib/gconv/gconv-modules"
            "${pkgs.glibc}/lib/gconv/gconv-modules.d"
          ];
          services.image-install = {
            description = "Install ${release} from signed media";
            requires = [
              "sysusr-usr.mount"
              "sysinit.target"
              "systemd-pcrosseparator.service"
              "systemd-pcrphase-initrd.service"
            ];
            after = [
              "sysusr-usr.mount"
              "sysinit.target"
            ];
            unitConfig = {
              DefaultDependencies = false;
              AssertSecurity = [
                "uefi-secureboot"
                "measured-os"
              ];
              SuccessAction = "poweroff-force";
              FailureAction = "poweroff-force";
            };
            serviceConfig = {
              Type = "oneshot";
              StandardInput = "tty-force";
              StandardOutput = "tty";
              StandardError = "tty";
              # CopyBlocks=auto finds the source partitions through /usr.
              BindReadOnlyPaths = [
                "/sysusr/usr:/usr"
                "/sys/firmware/efi/efivars"
              ];
              ExecStart = lib.getExe install;
            };
            environment = {
              # /bin also points into /usr. Keep using the initrd tools.
              PATH = config.boot.initrd.systemd.contents."/usr/bin".source;
              TMPDIR = "/tmp";
            };
          };
        };
      };
    };
  };
  inherit (nixpkgs.lib.nixosSystem { modules = [ installer ]; }) config;
in
lib.asserts.checkAssertWarn config.assertions config.warnings {
  initrd = "${config.system.build.initialRamdisk}/${config.system.boot.loader.initrdFile}";
  cmdline = toString config.boot.kernelParams;
}
