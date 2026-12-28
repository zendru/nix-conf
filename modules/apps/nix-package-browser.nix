{ pkgs, ... }:

{
  environment.systemPackages = [
    (pkgs.callPackage ../../pkgs/nix-package-browser/nix-package-browser.nix { })
  ];
}
