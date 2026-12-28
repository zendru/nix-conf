{
  config,
  lib,
  pkgs,
  ...
}:

let
  # Kernel não-EAC do CachyOS (CONFIG_PCI_ACS_OVERRIDE=y), usado só na
  # especialização `windows-vfio`. O boot padrão continua no kernel EAC.
  vfioKernel = pkgs.callPackage ../../pkgs/kernel/linux-cachyos.nix { };
  vfioKernelPackages = pkgs.linuxPackagesFor vfioKernel;

  # RX 5500 XT (Navi 10) + áudio HDMI/DisplayPort da placa.
  vfioDeviceIds = [
    "1002:7340"
    "1002:ab38"
  ];
  vfioIds = lib.concatStringsSep "," vfioDeviceIds;

  # A especialização herda toda a configuração do sistema; só removemos
  # os parâmetros que prendem o boot EAC (lockdown/module.sig_enforce),
  # mantendo o resto (root=fstab, sysctl, overdrive, lsm etc.).
  parentKernelParams = config.boot.kernelParams;
  vfioKernelParams =
    lib.filter (p: p != "lockdown=integrity" && p != "module.sig_enforce=1") parentKernelParams
    ++ [
      "pcie_acs_override=downstream,multifunction"
      "vfio-pci.ids=${vfioIds}"
    ];

  # O systemd-boot copia o bzImage para /boot/EFI/nixos/<store>-bzImage.efi
  # e só verifica assinatura Secure Boot nesse arquivo. Como o kernel do
  # CachyOS padrão vem sem assinatura, assinamos a cópia no /boot com a
  # chave db local do sbctl (já inscrita no firmware) depois que o builder
  # do systemd-boot roda.
  vfioKernelStoreDir = baseNameOf (toString vfioKernel);
  efiMountPoint = config.boot.loader.efi.efiSysMountPoint;
  vfioKernelEfi = "${efiMountPoint}/EFI/nixos/${vfioKernelStoreDir}-bzImage.efi";
in
{
  # `isSpecialisation` é true dentro da própria especialização; sem essa
  # guarda o módulo tentaria filtrar os kernelParams do filho com base no
  # próprio filho (recursão).
  config = lib.mkIf (!config.isSpecialisation) {
    boot.loader.systemd-boot.extraInstallCommands = ''
      # Assina o kernel da especialização windows-vfio com a chave local
      # do sbctl (o arquivo já assinado é reconhecido e não é reassinado).
      vfio_kernel_efi=${lib.escapeShellArg vfioKernelEfi}
      if [ -f "$vfio_kernel_efi" ]; then
        if ! ${pkgs.sbsigntool}/bin/sbverify --list "$vfio_kernel_efi" 2>/dev/null \
            | ${pkgs.gnugrep}/bin/grep -q '^signature'; then
          if [ -r /var/lib/sbctl/keys/db/db.key ] && [ -r /var/lib/sbctl/keys/db/db.pem ]; then
            ${pkgs.coreutils}/bin/rm -f "$vfio_kernel_efi.signed"
            ${pkgs.sbsigntool}/bin/sbsign \
              --key /var/lib/sbctl/keys/db/db.key \
              --cert /var/lib/sbctl/keys/db/db.pem \
              --output "$vfio_kernel_efi.signed" \
              "$vfio_kernel_efi"
            ${pkgs.coreutils}/bin/mv "$vfio_kernel_efi.signed" "$vfio_kernel_efi"
          else
            echo "aviso: chaves db do sbctl ausentes; kernel windows-vfio ficará sem assinatura Secure Boot" >&2
          fi
        fi
      fi
    '';

    specialisation.windows-vfio = {
      inheritParentConfig = true;
      configuration = { lib, ... }: {
        boot.kernelPackages = lib.mkForce vfioKernelPackages;
        boot.kernelParams = lib.mkForce vfioKernelParams;

        # Carrega vfio-pci já no initrd, antes do amdgpu existir no stage 2,
        # para a 5500 XT ser vinculada ao VFIO em vez de virar GPU do KDE.
        boot.initrd.kernelModules = [
          "vfio"
          "vfio_iommu_type1"
          "vfio_pci"
        ];

        # Também garante o bind em stage 2 (via modprobe, não só cmdline).
        boot.extraModprobeConfig = ''
          options vfio-pci ids=${vfioIds}
        '';
      };
    };
  };
}
