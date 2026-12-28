{ pkgs, ... }:

{
  environment.systemPackages = [
    (pkgs.callPackage ../../pkgs/gpu-launcher/gpu-launcher.nix { })
  ];
}
