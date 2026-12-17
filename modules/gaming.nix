{ inputs, lib, pkgs, ... }:

let
  # dmem cgroup (Valve VRAM priority patch) — o kernel CachyOS já traz a parte do kernel
  dmemcgBooster = pkgs.callPackage ../pkgs/dmemcg-booster.nix { };
  kcgroupsDmemcg = pkgs.callPackage ../pkgs/kcgroups-dmemcg.nix { };
  plasmaForegroundBooster = pkgs.callPackage ../pkgs/plasma-foreground-booster.nix {
    kcgroups-dmemcg = kcgroupsDmemcg;
  };

  # Heroic roda dentro de um FHS (bwrap); sem isso ele não enxerga o
  # mangohud/gamemode instalados no sistema.
  heroicWithExtras = pkgs.heroic.override {
    extraPkgs = p: [
      p.gamescope
      p.mangohud
      p.gamemode
    ];
  };

  # TwintailLauncher também roda em FHS (bwrap). O override mantém as
  # dependências originais do flake e adiciona os extras no /usr/bin e
  # /usr/lib do rootfs, para as opções de MangoHud/GameMode/Gamescope
  # funcionarem nos jogos.
  twintaillauncherWithExtras =
    inputs.twintaillauncher.packages.${pkgs.stdenv.hostPlatform.system}.default.override {
      targetPkgs = p: [
        p.gtk3
        p.glib
        p.cairo
        p.pango
        p.gdk-pixbuf
        p.harfbuzz
        p.webkitgtk_4_1
        p.libsoup_3
        p.openssl
        p.vulkan-loader
        p.glib-networking
        p.libayatana-appindicator
        p.coreutils
        p.bash
        p.mangohud
        p.gamemode
        p.gamescope
      ] ++ lib.optionals (p.stdenv.hostPlatform.isx86_64) [
        p.pkgsi686Linux.glibc
        p.pkgsi686Linux.gcc-unwrapped.lib
      ];
    };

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

  # Gravação de tela por atalho (gpu-screen-recorder).
  # O módulo do NixOS instala o wrapper gsr-kms-server com cap_sys_admin,
  # então -w screen grava o monitor sem pedir senha.
  gsrNotify = pkgs.writeShellScriptBin "gsr-notify" ''
    notify-send --app-name="Gravação" --icon=media-record \
      "Vídeo salvo" "''${1##*/}"
  '';

  gravarIniciar = pkgs.writeShellApplication {
    name = "gravar-iniciar";
    text = ''
      dir="$HOME/Vídeos/Gravações"
      mkdir -p "$dir"
      pidfile="''${XDG_RUNTIME_DIR:-/tmp}/gsr-recording.pid"
      log="''${XDG_RUNTIME_DIR:-/tmp}/gsr-recording.log"

      if [[ -f "$pidfile" ]] && kill -0 "$(cat "$pidfile")" 2>/dev/null; then
        notify-send --app-name="Gravação" "Já está gravando" "Use o atalho de parar."
        exit 0
      fi

      file="$dir/$(date +%Y-%m-%d_%H-%M-%S).mp4"
      nohup gpu-screen-recorder \
        -w screen \
        -f 75 \
        -a default_output \
        -k h264 \
        -bm cbr -q 20000 \
        -sc ${gsrNotify}/bin/gsr-notify \
        -o "$file" >"$log" 2>&1 &
      pid=$!
      echo "$pid" >"$pidfile"

      # Confere se o processo realmente subiu (permissão/VAAPI etc.)
      sleep 1
      if ! kill -0 "$pid" 2>/dev/null; then
        notify-send --app-name="Gravação" "Falha ao gravar" "Veja o log: $log"
        rm -f "$pidfile"
        exit 1
      fi

      notify-send --app-name="Gravação" "Gravando" "$(basename "$file")"
    '';
  };

  gravarParar = pkgs.writeShellApplication {
    name = "gravar-parar";
    text = ''
      pidfile="''${XDG_RUNTIME_DIR:-/tmp}/gsr-recording.pid"

      if [[ ! -f "$pidfile" ]]; then
        notify-send --app-name="Gravação" "Nada para parar" "Nenhuma gravação em andamento."
        exit 0
      fi

      pid="$(cat "$pidfile")"
      if kill -0 "$pid" 2>/dev/null; then
        kill -INT "$pid"
        notify-send --app-name="Gravação" "Salvando vídeo" "Aguarde alguns segundos."
      else
        notify-send --app-name="Gravação" "Nada para parar" "A gravação já terminou."
        rm -f "$pidfile"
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

  # Gravação de tela com aceleração de GPU (atalhos: ver instruções)
  programs.gpu-screen-recorder.enable = true;

  # Ferramentas de jogo
  environment.systemPackages = with pkgs; [
    goverlay
    heroicWithExtras
    twintaillauncherWithExtras
    protonplus
    protontricks
    vkbasalt
    gamePerformance
    libnotify
    gravarIniciar
    gravarParar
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

  # VRAM prioritária para o jogo em foco (Valve dmem cgroup).
  # Requer kernel com CONFIG_CGROUP_DMEM (CachyOS >= 7.0rc7).
  systemd.services.dmemcg-booster-system = {
    description = "Enable dmem cgroup VRAM limits (system level)";
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      ExecStart = "${dmemcgBooster}/bin/dmemcg-booster --use-system-bus";
      Restart = "on-failure";
      RestartSec = 5;
    };
  };

  systemd.user.services.dmemcg-booster = {
    description = "Enable dmem cgroup VRAM limits (user level)";
    wantedBy = [ "graphical-session-pre.target" ];
    serviceConfig = {
      ExecStart = "${dmemcgBooster}/bin/dmemcg-booster";
      Restart = "on-failure";
      RestartSec = 5;
    };
  };

  # Move a janela em foco para o cgroup com VRAM prioritária.
  systemd.user.services.plasma-foreground-booster = {
    description = "Prioritize VRAM for the foreground app in Plasma";
    partOf = [ "graphical-session.target" ];
    after = [ "plasma-plasmashell.service" ];
    wantedBy = [ "plasma-core.target" ];
    serviceConfig = {
      Type = "dbus";
      BusName = "org.kde.foreground-booster";
      ExecStart = "${plasmaForegroundBooster}/bin/foreground_booster";
      Restart = "on-failure";
      RestartSec = 5;
      Slice = "background.slice";
    };
  };
}
