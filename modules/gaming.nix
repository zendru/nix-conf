{ pkgs,inputs, ... }:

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
    mangohud
    inputs.twintail.packages.${pkgs.stdenv.hostPlatform.system}.default
  ];
  
  hardware.amdgpu.overdrive.enable = true;
  services.lact.enable = true;
  services.zerotierone.enable = true;
  services.tailscale.enable = true;
  services.sunshine.enable = true;
  
  
  services.scx-loader = {
  enable = true;
  config = {
    default_sched = "scx_lavd";
    default_mode = "Gaming";
  };
};

}
