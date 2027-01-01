{
  inputs,
  lib,
  pkgs,
  ...
}:

let
  # dmem cgroup (Valve VRAM priority patch) — o kernel CachyOS já traz a parte do kernel
  dmemcgBooster = pkgs.callPackage ../../pkgs/gaming/dmemcg-booster.nix { };
  performanceProfileAvailable = pkgs.writeShellScript "performance-profile-available" ''
    [[ "$(${pkgs.power-profiles-daemon}/bin/powerprofilesctl list)" == *performance:* ]]
  '';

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
      jq
      libnotify
      umbriel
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

            # Prioriza sempre o monitor conectado na RX 7600 (75 Hz) mesmo se
            # HDMI-A-1/HDMI-A-2 inverterem entre boots; fallback para o de maior Hz.
            target="''${GSR_TARGET:-}"
            if [[ -z "$target" && -e /dev/dri/rx7600 ]]; then
              rx7600_card="$(basename "$(readlink -f /dev/dri/rx7600)")"
              rx7600_outputs=()
              for conn in /sys/class/drm/"$rx7600_card"-*; do
                [[ -r "$conn/status" ]] || continue
                if [[ "$(cat "$conn/status")" == "connected" ]]; then
                  name="''${conn##*/"$rx7600_card"-}"
                  rx7600_outputs+=("$name")
                fi
              done
              if [[ ''${#rx7600_outputs[@]} -eq 1 ]]; then
                target="''${rx7600_outputs[0]}"
              elif [[ ''${#rx7600_outputs[@]} -gt 1 ]]; then
                target="$(umbriel outputs --json 2>/dev/null | jq -r --argjson allowed "$(printf '%s
      ' "''${rx7600_outputs[@]}" | jq -R . | jq -s .)" '
                  [.[] | select(.enabled and (.name as $n | $allowed | index($n)))]
                  | sort_by(-([.modes[]? | select(.current) | .refresh_mhz][0] // 0))
                  | .[0].name // empty
                ' || true)"
                target="''${target:-''${rx7600_outputs[0]}}"
              fi
            fi
            if [[ -z "$target" ]]; then
              target="$(umbriel outputs --json 2>/dev/null | jq -r '
                [.[] | select(.enabled)]
                | sort_by(-([.modes[]? | select(.current) | .refresh_mhz][0] // 0))
                | .[0].name // empty
              ' || true)"
            fi
            target="''${target:-screen}"

            file="$dir/$(date +%Y-%m-%d_%H-%M-%S).mp4"
            # AAC + CFR 60 fps em MP4: o áudio Opus e o VFR a 75 fps do padrão do
            # gpu-screen-recorder não são aceitos pelo transcodificador do WhatsApp
            # Web ("formato incompatível"). H.264/AAC CFR 60 é compatível.
            # Mantém captura e encode na RX 7600 (sem disputar com a RX 5500 XT).
            # O socket IPC permite parar e esperar o arquivo terminar de ser salvo.
            DRI_PRIME="pci-0000_0a_00_0" MESA_VK_DEVICE_SELECT="1002:7480!" \
            nohup gpu-screen-recorder \
              -w "$target" \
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
              "Gravação iniciada ($target)" "$(basename "$file")"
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
      # O Ryzen 5 3500X não tem iGPU. Desliga a heurística de potência
      # integrada do GameMode sem consultar os contadores Intel RAPL.
      general.igpu_power_threshold = 10000;
      custom = {
        start = "${pkgs.systemd}/bin/systemctl --user start wildos-game-performance-hold.service";
        end = "${pkgs.systemd}/bin/systemctl --user stop wildos-game-performance-hold.service";
      };
    };
  };
  # O hold do PPD termina junto com o GameMode (ou no logout). O systemd
  # encerra o processo e o filho sem depender de PID salvo em disco.
  systemd.user.services.wildos-game-performance-hold = {
    description = "Hold the performance power profile while GameMode is active";
    partOf = [
      "gamemoded.service"
      "graphical-session.target"
    ];
    serviceConfig = {
      ExecCondition = "${performanceProfileAvailable}";
      ExecStart = "${pkgs.power-profiles-daemon}/bin/powerprofilesctl launch -p performance -r GameMode -- ${pkgs.coreutils}/bin/sleep infinity";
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
    extraRules = [
      # Minecraft Java não deve cair em prioridade baixa (NI 16) quando há TTS/bot rodando.
      {
        name = "java";
        cmdlines = [ "minecraft" ];
        type = "Game";
      }
      # Mantém o Kokoro TTS em baixa prioridade para não competir com jogos.
      {
        name = "python3.14";
        cmdlines = [ "voice-server.py" ];
        nice = 10;
      }
      {
        name = "python3";
        cmdlines = [ "voice-server.py" ];
        nice = 10;
      }
    ];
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

}
