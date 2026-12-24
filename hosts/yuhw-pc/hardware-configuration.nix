{
  config,
  lib,
  modulesPath,
  ...
}:

{
  imports = [ (modulesPath + "/installer/scan/not-detected.nix") ];

  boot.initrd.availableKernelModules = [
    "xhci_pci"
    "ahci"
    "nvme"
    "usb_storage"
    "usbhid"
    "sd_mod"
  ];
  boot.initrd.kernelModules = [ ];
  boot.kernelModules = [ "kvm-amd" ];
  boot.extraModulePackages = [ ];

  fileSystems."/" = {
    device = "/dev/disk/by-label/NIXROOT";
    fsType = "btrfs";
    options = [
      "compress=zstd"
      "noatime"
    ];
  };

  fileSystems."/boot" = {
    device = "/dev/disk/by-label/NIXBOOT";
    fsType = "vfat";
    options = [
      "fmask=0077"
      "dmask=0077"
    ];
  };

  # HDD mecânico de 1TB (/dev/sdb) só para jogos.
  # autodefrag é recomendado em disco rotacional: desfragmenta aos poucos o que
  # a Steam reescreve em updates, reduzindo seeks. Não usar em SSD.
  fileSystems."/mnt/Jogos" = {
    device = "/dev/disk/by-uuid/a26bc13c-c5a6-4b90-a8b3-dfef3f16a2c9";
    fsType = "btrfs";
    options = [
      "noatime"
      "nofail"
      "compress=zstd"
      "autodefrag"
    ];
  };

  swapDevices = [ ];

  networking.useDHCP = lib.mkDefault true;

  nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";
  hardware.cpu.amd.updateMicrocode = lib.mkDefault config.hardware.enableRedistributableFirmware;
}
