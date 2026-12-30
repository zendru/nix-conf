{
  inputs,
  lib,
  pkgs,
  ...
}:

let
  # dmem cgroup (Valve VRAM priority patch) — o kernel CachyOS já traz a parte do kernel
  dmemcgBooster = pkgs.callPackage ../../pkgs/gaming/dmemcg-booster.nix { };
  kcgroupsDmemcg = pkgs.callPackage ../../pkgs/gaming/kcgroups-dmemcg.nix { };
  plasmaForegroundBooster = pkgs.callPackage ../../pkgs/gaming/plasma-foreground-booster.nix {
    kcgroups-dmemcg = kcgroupsDmemcg;
  };

  # Segura o perfil performance do PPD enquanto o GameMode estiver ativo.
  # Usa um hold do PPD (via powerprofilesctl launch) em vez de "set": assim
  # o perfil escolhido manualmente/por game-performance é preservado quando
  # o jogo fecha, e holds simultâneos (GameMode + game-performance) não se
  # atrapalham.
  wildosPerfHold = pkgs.writeShellApplication {
    name = "wildos-perf-hold";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.procps
      pkgs.power-profiles-daemon
    ];
    text = ''
      state_dir="''${XDG_RUNTIME_DIR:-/tmp}/wildos"
      pidfile="$state_dir/gamemode-hold.pid"
      mkdir -p "$state_dir"

      stop_hold() {
        if [ -r "$pidfile" ]; then
          local pid
          pid="$(cat "$pidfile")"
          if kill -0 "$pid" 2>/dev/null; then
            pkill -TERM -P "$pid" 2>/dev/null || true
            kill -TERM "$pid" 2>/dev/null || true
          fi
          rm -f "$pidfile"
        fi
      }

      start_hold() {
        stop_hold
        # Sem perfil performance (ex.: acpi-cpufreq) não há o que segurar.
        if [[ "$(powerprofilesctl list 2>/dev/null)" != *performance:* ]]; then
          exit 0
        fi
        nohup powerprofilesctl launch -p performance -r "GameMode" \
          -- sleep infinity >/dev/null 2>&1 &
        echo $! > "$pidfile"
      }

      case "''${1:-}" in
        start) start_hold ;;
        stop) stop_hold ;;
        *) echo "Uso: wildos-perf-hold {start|stop}" >&2; exit 2 ;;
      esac
    '';
  };

  # O Clang 23 passou a tratar -Wincompatible-pointer-types como erro por
  # padrão; o configure do gnustep-base (dependência do Bottles) testa
  # -fconstant-string-class com código que gera esse aviso.
  # O ajuste de NSBackgroundActivityScheduler.h já vem no nixpkgs atual
  # (patch b4feee.../i61...), então não precisa mais duplicar aqui.
  fixGNUstepBaseAttrs = old: {
    env = (old.env or { }) // {
      NIX_CFLAGS_COMPILE = (old.env.NIX_CFLAGS_COMPILE or "") + " -Wno-error=incompatible-pointer-types";
    };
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
    inputs.twintaillauncher.packages.${pkgs.stdenv.hostPlatform.system}.default.override
      {
        targetPkgs =
          p:
          [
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
          ]
          ++ lib.optionals (p.stdenv.hostPlatform.isx86_64) [
            p.pkgsi686Linux.glibc
            p.pkgsi686Linux.gcc-unwrapped.lib
          ];
      };

  # Port fiel do /usr/bin/game-performance do cachyos-settings
  gamePerformance = pkgs.writeShellApplication {
    name = "game-performance";
    runtimeInputs = with pkgs; [
      power-profiles-daemon
      systemd
    ];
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
  gravarIniciar = pkgs.writeShellApplication {
    name = "gravar-iniciar";
    runtimeInputs = with pkgs; [
      coreutils
      gpu-screen-recorder
      libnotify
    ];
    text = ''
      dir="$HOME/Vídeos/Gravações"
      mkdir -p "$dir"
      runtime="''${XDG_RUNTIME_DIR:-/tmp}"
      pidfile="$runtime/gsr-recording.pid"
      socket="$runtime/gsr-recording.sock"
      log="$runtime/gsr-recording.log"

      if [[ -f "$pidfile" ]] && kill -0 "$(cat "$pidfile")" 2>/dev/null; then
        notify-send --app-name="Gravação" --icon=media-record \
          "Já está gravando" "Use o atalho de parar para salvar."
        exit 0
      fi
      # Um encerramento inesperado deixa pid/socket antigos no runtime.
      rm -f "$pidfile" "$socket"

      file="$dir/$(date +%Y-%m-%d_%H-%M-%S).mp4"
      # AAC + CFR 60 fps em MP4: o áudio Opus e o VFR a 75 fps do padrão do
      # gpu-screen-recorder não são aceitos pelo transcodificador do WhatsApp
      # Web no ZapZap ("formato incompatível"). H.264/AAC CFR 60 é compatível.
      # O socket IPC permite parar e esperar o arquivo terminar de ser salvo.
      nohup gpu-screen-recorder \
        -w screen \
        -f 60 \
        -fm cfr \
        -a default_output \
        -ac aac \
        -k h264 \
        -bm cbr -q 20000 \
        -ipc "$socket" \
        -o "$file" >"$log" 2>&1 &
      pid=$!
      echo "$pid" >"$pidfile"

      # Confere se o processo e o servidor KMS realmente subiram.
      for _ in $(seq 1 30); do
        kill -0 "$pid" 2>/dev/null || break
        [[ -S "$socket" ]] && break
        sleep 0.1
      done
      if ! kill -0 "$pid" 2>/dev/null; then
        notify-send --app-name="Gravação" --icon=dialog-error \
          "Falha ao gravar" "Veja o log: $log"
        rm -f "$pidfile" "$socket"
        exit 1
      fi
      if [[ ! -S "$socket" ]]; then
        kill -INT "$pid" 2>/dev/null || true
        notify-send --app-name="Gravação" --icon=dialog-error \
          "Falha ao iniciar a gravação" "O gravador não respondeu a tempo. Veja: $log"
        rm -f "$pidfile" "$socket"
        exit 1
      fi

      notify-send --app-name="Gravação" --icon=media-record --expire-time=3000 \
        "Gravação iniciada" "$(basename "$file")"
    '';
  };

  gravarParar = pkgs.writeShellApplication {
    name = "gravar-parar";
    runtimeInputs = with pkgs; [
      coreutils
      gpu-screen-recorder
      libnotify
    ];
    text = ''
      runtime="''${XDG_RUNTIME_DIR:-/tmp}"
      pidfile="$runtime/gsr-recording.pid"
      socket="$runtime/gsr-recording.sock"

      if [[ ! -f "$pidfile" ]] || ! kill -0 "$(cat "$pidfile")" 2>/dev/null; then
        rm -f "$pidfile" "$socket"
        notify-send --app-name="Gravação" --icon=media-record \
          "Nenhuma gravação em andamento" "Use o atalho de iniciar para gravar."
        exit 0
      fi
      if [[ ! -S "$socket" ]]; then
        notify-send --app-name="Gravação" --icon=dialog-error \
          "Não foi possível parar" "A gravação não respondeu; veja o log em $runtime/gsr-recording.log."
        exit 1
      fi

      # O gsr-cli espera o MP4 ser finalizado antes de retornar o caminho salvo.
      saved="$(gsr-cli -ipc "$socket" stop 2>/dev/null | tail -n 1 || true)"
      rm -f "$pidfile" "$socket"
      if [[ -n "$saved" ]]; then
        notify-send --app-name="Gravação" --icon=media-record --expire-time=5000 \
          "Gravação salva" "$(basename "$saved")"
      else
        notify-send --app-name="Gravação" --icon=dialog-information \
          "Gravação finalizada" "O arquivo foi salvo em Vídeos/Gravações."
      fi
    '';
  };
in
{
  # Drivers / GPU
  # Mesa estável do nixpkgs (cacheado). O módulo/flake do chaotic continua
  # habilitado para facilitar voltar ao mesa-git quando estabilizar.
  nixpkgs.overlays = lib.mkAfter [
    (_final: prev: {
      gnustep-base = prev.gnustep-base.overrideAttrs fixGNUstepBaseAttrs;
    })
  ];
  hardware.amdgpu.overdrive.enable = true;
  environment.sessionVariables = {
    AMD_VULKAN_ICD = "RADV";
    # Só a RX 7600 no sistema; não força DRI_PRIME/MESA_VK_DEVICE_SELECT.
    # Cache de shaders maior = menos engasgo ao revisitar mapas/áreas
    MESA_SHADER_CACHE_MAX_SIZE = "12G";
    # OpenGL em thread separada (alguns jogos e emuladores)
    mesa_glthread = "true";
    # Decodificação de vídeo por hardware na AMD (Sunshine, gravação, vídeo)
    LIBVA_DRIVER_NAME = "radeonsi";
  };

  boot.kernel.sysctl = {
    # Vários jogos via Proton estouram o limite padrão (65530) de mapas de memória
    "vm.max_map_count" = 16777216;
    # Combina com o zram: evita swap desnecessário
    "vm.swappiness" = 10;
    "vm.vfs_cache_pressure" = 50;
  };

  # Páginas grandes em madvise: menos stutter de alocação
  # gpu_recovery: recupera a GPU de um hang em vez de travar o sistema
  boot.kernelParams = [
    "transparent_hugepage=madvise"
    "amdgpu.gpu_recovery=1"
  ];

  # Steam
  programs.steam = {
    enable = true;
    extraPackages = with pkgs; [
      mangohud
      gamemode
    ];
    package = pkgs.steamWithMillennium;
  };
  hardware.steam-hardware.enable = true;
  hardware.uinput.enable = true;

  # GameMode & Gamescope
  programs.gamemode = {
    enable = true;
    settings = {
      # O PPD controla governor/EPP (amd-pstate-epp); não deixamos o GameMode
      # mexer no governor por fora, para não brigar com o perfil manual.
      custom = {
        start = "${wildosPerfHold}/bin/wildos-perf-hold start";
        end = "${wildosPerfHold}/bin/wildos-perf-hold stop";
      };
    };
  };
  programs.gamescope = {
    enable = true;
    # Permite o gamescope dar prioridade (nice) a si mesmo
    capSysNice = true;
  };

  # Gravação de tela com aceleração de GPU (atalhos: ver instruções)
  programs.gpu-screen-recorder.enable = true;

  # Ferramentas de jogo
  environment.systemPackages = with pkgs; [
    goverlay
    heroicWithExtras
    twintaillauncherWithExtras
    protonplus
    protontricks
    gamescope
    lutris
    umu-launcher
    bottles
    mangohud
    vkbasalt
    gamePerformance
    wildosPerfHold
    libnotify
    gravarIniciar
    gravarParar

    # Launchers de loja
    # O overlay do chaotic sobrescreve o epic-games-launcher com uma versão
    # antiga (0.130). Aqui chamamos a definição direto do nixpkgs fixado (0.136).
    (pkgs.callPackage (pkgs.path + "/pkgs/by-name/ep/epic-games-launcher/package.nix") { })

    # Emuladores
    pcsx2 # PS2
    rpcs3 # PS3
    dolphin-emu # GameCube / Wii
    cemu # Wii U (Breath of the Wild)
    melonds # Nintendo DS
    rmg # N64 (Rosalie's Mupen GUI)
    # RetroArch só com os cores que interessam (o pacote padrão vem sem core)
    (retroarch.withCores (
      cores: with cores; [
        snes9x # SNES
        mgba # GBA
        gambatte # GB / GBC
        nestopia # NES
        mupen64plus # N64
        melonds # DS
        swanstation # PS1 (fork do DuckStation)
      ]
    ))
    steam-rom-manager # integra ROMs/jogos na Steam
  ];

  # Serviços
  # Mata o processo mais guloso antes de o sistema congelar por falta de RAM
  services.earlyoom.enable = true;

  services.ananicy = {
    enable = true;
    package = pkgs.ananicy-cpp;
    rulesProvider = pkgs.ananicy-rules-cachyos;
    settings.cgroup_realtime_workaround = false;
  };

  services.lact.enable = true;
  services.zerotierone.enable = true;
  services.tailscale.enable = true;
  # Abre a UDP 41641 para conexões diretas (evita cair no relay DERP).
  services.tailscale.openFirewall = true;

  services.sunshine = {
    enable = true;
    autoStart = true;
    capSysAdmin = true;
    openFirewall = true;
    settings = {
      encoder = "vaapi";
    };
  };

  services.scx-loader = {
    enable = true;
    config = {
      default_sched = "scx_lavd";
      default_mode = "Auto";
      scheds = {
        scx_lavd = {
          # Segue o perfil ativo do PPD: performance em jogo, balanced fora.
          auto_mode = [
            "--autopower"
            "--pinned-slice-us"
            "500"
          ];
        };
      };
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
