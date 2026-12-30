{ pkgs, ... }:

let
  nixUpdaterTray = pkgs.callPackage ../../pkgs/nix-updater/nix-updater-tray.nix { };
in
{
  environment.systemPackages = [ nixUpdaterTray ];

  systemd.user.services.nix-updater-tray = {
    description = "Atualizador do sistema na bandeja (flake update + rebuild)";
    wantedBy = [ "graphical-session.target" ];
    partOf = [ "graphical-session.target" ];
    after = [ "graphical-session.target" ];
    path = [ "/run/current-system/sw" ];
    serviceConfig = {
      ExecStart = "${nixUpdaterTray}/bin/nix-updater-tray --tray";
      Restart = "on-failure";
      RestartSec = 3;
    };
  };
}
