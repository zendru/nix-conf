{
  inputs,
  lib,
  pkgs,
  ...
}:

let
  # dmem cgroup (Valve VRAM priority patch) — o kernel CachyOS já traz a parte do kernel
  dmemcgBooster = pkgs.callPackage ../pkgs/dmemcg-booster.nix { };
  kcgroupsDmemcg = pkgs.callPackage ../pkgs/kcgroups-dmemcg.nix { };
  plasmaForegroundBooster = pkgs.callPackage ../pkgs/kde/plasma-foreground-booster.nix {
    kcgroups-dmemcg = kcgroupsDmemcg;
  };

  # O Clang 23 passou a tratar -Wincompatible-pointer-types como erro por
  # padrão; o configure do gnustep-base (dependência do Bottles) testa
  # -fconstant-string-class com código que gera esse aviso.
  fixGNUstepBaseAttrs = old: {
    env = (old.env or { }) // {
      NIX_CFLAGS_COMPILE = (old.env.NIX_CFLAGS_COMPILE or "") + " -Wno-error=incompatible-pointer-types";
    };
    postPatch = (old.postPatch or "") + ''
      # O Clang 23 passou a rejeitar __block em ivar; o campo não precisa dele.
      substituteInPlace Headers/Foundation/NSBackgroundActivityScheduler.h \
        --replace-fail "BLOCK_SCOPE GSScheduledBlock _block;" "GSScheduledBlock _block;"
    '';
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
      # AAC + CFR 60 fps em MP4: o áudio Opus e o VFR a 75 fps do padrão do
      # gpu-screen-recorder não são aceitos pelo transcodificador do WhatsApp
      # Web no ZapZap ("formato incompatível"). H.264/AAC CFR 60 é compatível.
      nohup gpu-screen-recorder \
        -w screen \
        -f 60 \
        -fm cfr \
        -a default_output \
        -ac aac \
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
      general = {
        desiredgov = "performance";
        defaultgov = "powersave";
      };
      custom = {
        # O amd-pstate-epp não restaura o EPP sozinho ao sair do GameMode;
        # trocar o perfil do PPD restaura governor, EPP e o modo do scx_lavd.
        start = "${pkgs.power-profiles-daemon}/bin/powerprofilesctl set performance";
        end = "${pkgs.power-profiles-daemon}/bin/powerprofilesctl set balanced";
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
      adapter_name = "/dev/dri/renderD128";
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
