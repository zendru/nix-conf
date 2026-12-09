{ pkgs, inputs, ... }:

{
  # Steam
  programs.steam = {
    enable = true;
    extraPackages = with pkgs; [ mangohud ];
    package = pkgs.steamWithMillennium;
  };
  hardware.steam-hardware.enable = true;

  # GameMode & Gamescope
  programs.gamemode.enable = true;
  programs.gamescope.enable = true;

  # Epic Games Launcher & MangoHud
  environment.systemPackages = with pkgs; [
    mangohud
    vkbasalt
    epic-games-launcher
  ];

  hardware.amdgpu.overdrive.enable = true;
  services.lact.enable = true;
  services.zerotierone.enable = true;
  services.tailscale.enable = true;

  services.sunshine = {
    enable = true;
    autoStart = true;
    capSysAdmin = true;
    openFirewall = true;
    settings = {
      encoder = "vaapi";
      adapter_name = "/dev/dri/renderD128";
    };
  };

  services.scx-loader = {
    enable = true;
    config = {
      default_sched = "scx_lavd";
      default_mode = "Gaming";
    };
  };

}
