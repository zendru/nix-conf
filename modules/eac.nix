{ lib, pkgs, ... }:

{
  # Single-kernel Easy Anti-Cheat (Linux v2) using CachyOS pre-signed kernel
  boot = {
    kernelPackages = pkgs.cachyosEac.linuxPackages-cachyos-eac;
    kernelParams = [
      "lockdown=integrity"
      "iommu.passthrough=0"
      "module.sig_enforce=1"
      "sysctl.kernel.kexec_load_disabled=1"
    ];
  };

  security.lsm = lib.mkForce [
    "landlock"
    "lockdown"
    "yama"
    "integrity"
    "bpf"
  ];

  services.easyanticheat-eos = {
    enable = true;
    package = pkgs.cachyosEac.easyanticheat-eos-service;
    authorizedUsers = [ 1000 ];
    requireLockdown = true;
  };

  environment.systemPackages = with pkgs; [
    efibootmgr
    sbctl
  ];
}
