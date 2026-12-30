{ config, pkgs, ... }:

{
  environment.systemPackages = [
    (pkgs.callPackage ../../pkgs/nix-package-browser/nix-package-browser.nix {
      nixConfDir = "${config.users.users.Yuhw.home}/nix-conf";
    })
  ];
}
