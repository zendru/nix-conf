{ pkgs, ... }:

{
  # Steam
  programs.steam = {
    enable = true;
    extraPackages = with pkgs; [ mangohud ];
  };
  hardware.steam-hardware.enable = true;

  # GameMode & Gamescope
  programs.gamemode.enable = true;
  programs.gamescope.enable = true;

  # Epic Games Launcher & MangoHud
  environment.systemPackages = with pkgs; [
    epic-games-launcher
    mangohud
  ];
}
