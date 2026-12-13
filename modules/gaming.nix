{ inputs, pkgs, ... }:

let
  # Port fiel do /usr/bin/game-performance do cachyos-settings
  gamePerformance = pkgs.writeShellApplication {
    name = "game-performance";
    text = ''
      if command -v powerprofilesctl &>/dev/null; then
        PROFILE_CMD="powerprofilesctl"
      elif command -v tlpctl &>/dev/null; then
        PROFILE_CMD="tlpctl"
      else
        echo "Error: neither powerprofilesctl nor tlpctl found" >&2
        exit 1
      fi

      # Sem perfil performance (acpi-cpufreq / sem CPPC) roda direto
      if [[ "$("$PROFILE_CMD" list)" != *performance:* ]]; then
        exec "$@"
      fi

      if [ -n "''${GAME_PERFORMANCE_SCREENSAVER_ON:-}" ]; then
        exec "$PROFILE_CMD" launch -p performance \
          -r "Launched with CachyOS game-performance utility" -- "$@"
      else
        exec systemd-inhibit --why "CachyOS game-performance is running" \
          "$PROFILE_CMD" launch -p performance \
          -r "Launched with CachyOS game-performance utility" -- "$@"
      fi
    '';
  };
in
{
  # Drivers / GPU
  chaotic.mesa-git.enable = true;
  hardware.amdgpu.overdrive.enable = true;
  environment.sessionVariables.AMD_VULKAN_ICD = "RADV";

  # Steam
  programs.steam = {
    enable = true;
    extraPackages = with pkgs; [ mangohud ];
    package = pkgs.steamWithMillennium;
  };
  hardware.steam-hardware.enable = true;
  hardware.uinput.enable = true;

  # GameMode & Gamescope
  programs.gamemode.enable = true;
  programs.gamescope.enable = true;

  # Ferramentas de jogo
  environment.systemPackages = with pkgs; [
    goverlay
    heroic
    inputs.twintaillauncher.packages.${pkgs.stdenv.hostPlatform.system}.default
    protonplus
    protontricks
    vkbasalt
    gamePerformance
  ];

  # Serviços
  services.ananicy = {
    enable = true;
    package = pkgs.ananicy-cpp;
    rulesProvider = pkgs.ananicy-rules-cachyos;
    settings.cgroup_realtime_workaround = false;
  };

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
