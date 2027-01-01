{
  config,
  lib,
  pkgs,
  ...
}:

let
  airi = pkgs.callPackage ../../pkgs/airi/airi.nix { };

  tesseractPt = pkgs.tesseract.override {
    enableLanguages = [
      "eng"
      "por"
    ];
  };

  voicePython = pkgs.python3.withPackages (p: [
    p.numpy
    p.onnxruntime
    p.phonemizer
    p.pyopenjtalk
  ]);
  mcpPython = pkgs.python3.withPackages (p: [ p.dbus-python ]);

  airiVoiceSrc = pkgs.runCommand "airi-voice-scripts" { } ''
    mkdir -p "$out"
    cp ${../../pkgs/airi/voice-server.py} "$out/voice-server.py"
    cp ${../../pkgs/airi/voice-kokoro.py} "$out/voice-kokoro.py"
  '';

  airiVoiceServer = pkgs.writeShellApplication {
    name = "airi-voice-server";
    runtimeInputs = [
      pkgs.ffmpeg-headless
      pkgs.whisper-cpp-vulkan
    ];
    runtimeEnv = {
      AIRI_ESPEAK_LIB = "${pkgs.espeak-ng}/lib/libespeak-ng.so";
      AIRI_WHISPER_SERVER = "${pkgs.whisper-cpp-vulkan}/bin/whisper-server";
      # Whisper Vulkan roda exclusivamente na RX 5500 XT (~350 MB VRAM),
      # deixando a RX 7600 100% livre para jogos e desktop.
      MESA_VK_DEVICE_SELECT = "1002:7340!";
    };
    text = ''
      export AIRI_VOICE_DIR="''${AIRI_VOICE_DIR:-''${XDG_DATA_HOME:-$HOME/.local/share}/airi-voice}"
      exec ${voicePython}/bin/python3 ${airiVoiceSrc}/voice-server.py "$@"
    '';
  };

  airiVisionServer = pkgs.writeShellApplication {
    name = "airi-vision-server";
    runtimeInputs = [
      pkgs.llama-cpp-vulkan
    ];
    runtimeEnv = {
      # Trava o Vulkan estritamente na RX 5500 XT (8 GB dedicada),
      # mantendo a RX 7600 100% livre para jogos e desktop.
      MESA_VK_DEVICE_SELECT = "1002:7340!";
      AIRI_LLAMA_SERVER = "${pkgs.llama-cpp-vulkan}/bin/llama-server";
      # Quando a AIRI fecha, mantém o modelo quente por mais 90 segundos.
      AIRI_VISION_IDLE_SECONDS = "90";
    };
    text = ''
      export AIRI_VISION_DIR="''${AIRI_VISION_DIR:-''${XDG_DATA_HOME:-$HOME/.local/share}/airi-vision}"
      exec ${pkgs.python3}/bin/python3 ${../../pkgs/airi/vision-server.py} "$@"
    '';
  };

  airiMinecraftServer = pkgs.writeShellApplication {
    name = "airi-minecraft-server";
    runtimeInputs = [
      pkgs.nodejs_22
    ];
    text = ''
      export AIRI_MINECRAFT_DIR="''${AIRI_MINECRAFT_DIR:-''${XDG_DATA_HOME:-$HOME/.local/share}/airi-minecraft}"
      exec ${pkgs.nodejs_22}/bin/node ${../../pkgs/airi/minecraft-bot.mjs} "$@"
    '';
  };

  airiMcpServer = pkgs.writeShellApplication {
    name = "airi-mcp-server";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.dotool
      pkgs.ffmpeg-headless
      pkgs.grim
      pkgs.libnotify
      pkgs.pipewire
      pkgs.playerctl
      pkgs.systemd
      pkgs.umbriel
      pkgs.wireplumber
      pkgs.wl-clipboard
      pkgs.xdg-utils
      pkgs.ydotool
      pkgs.yt-dlp
      tesseractPt
    ];
    text = ''
      export PATH="$PATH:/run/current-system/sw/bin"
      export YDOTOOL_SOCKET="''${YDOTOOL_SOCKET:-''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/.ydotool_socket}"
      export AIRI_MEMORY_DB="''${AIRI_MEMORY_DB:-''${XDG_DATA_HOME:-$HOME/.local/share}/airi/memory.db}"
      export AIRI_OPENCODE_CONFIG=${../../pkgs/airi/opencode-consult.json}
      exec ${mcpPython}/bin/python3 ${../../pkgs/airi/mcp-server.py} "$@"
    '';
  };
in
{
  environment.systemPackages = [
    airi
    airiVoiceServer
    airiVisionServer
    airiMinecraftServer
    airiMcpServer
  ];

  # Servidor local de voz da Iru (TTS Kokoro PT-BR/JP + STT Whisper) em 127.0.0.1:17864.
  # Binários, Python e espeak-ng vêm declarativamente do Nix (imune ao GC);
  # apenas os modelos (.onnx/.bin/.json) e o token ficam em ~/.local/share/airi-voice.
  systemd.user.services.airi-voice = {
    description = "AIRI (Iru) — Kokoro Alpha/Dora e Whisper local";
    wantedBy = [ "default.target" ];
    unitConfig.ConditionPathExists = "${config.users.users.Yuhw.home}/.local/share/airi-voice/token";
    serviceConfig = {
      ExecStart = "${airiVoiceServer}/bin/airi-voice-server";
      Restart = "on-failure";
      RestartSec = 5;
      Nice = 10;
      MemoryHigh = "1.5G";
      NoNewPrivileges = true;
      UMask = "0077";
    };
  };

  # Qwen3-VL-4B na RX 5500 XT: 17865 para visão, 17866 para chat compatível com OpenAI.
  # Mantém o modelo disponível enquanto a AIRI estiver aberta.
  systemd.user.services.airi-vision = {
    description = "AIRI — Chat e visão locais (Qwen3-VL-4B na RX 5500 XT)";
    wantedBy = [ "default.target" ];
    unitConfig.ConditionPathExists = "${config.users.users.Yuhw.home}/.local/share/airi-vision/model.gguf";
    serviceConfig = {
      ExecStart = "${airiVisionServer}/bin/airi-vision-server";
      Restart = "on-failure";
      RestartSec = 5;
      Nice = 10;
      MemoryHigh = "2G";
      NoNewPrivileges = true;
      UMask = "0077";
    };
  };

  # Daemon local ydotoold (uinput) restrito ao socket privado do usuário (%t/.ydotool_socket)
  # para permitir digitação e cliques sob demanda via airi-mcp-server sem expor rede.
  systemd.user.services.airi-ydotool = {
    description = "AIRI — Daemon local de teclado/mouse (ydotoold)";
    wantedBy = [ "default.target" ];
    serviceConfig = {
      ExecStart = "${pkgs.ydotool}/bin/ydotoold --socket-path=%t/.ydotool_socket --socket-perm=0600";
      Restart = "on-failure";
      RestartSec = 3;
      NoNewPrivileges = true;
      UMask = "0077";
    };
  };

  # Microfone virtual exclusivo da Iru no PipeWire ("Microfone Virtual da Iru (AIRI)").
  # Permite que ela envie áudios reais com a própria voz (Kokoro jf_alpha) para
  # WhatsApp/ZapFast, Discord, Antigravity/Gemini ou qualquer app sem depender do microfone físico.
  systemd.user.services.airi-virtual-mic = {
    description = "AIRI (Iru) — Microfone virtual PipeWire exclusivo";
    wantedBy = [ "default.target" ];
    after = [
      "pipewire.service"
      "wireplumber.service"
    ];
    serviceConfig = {
      ExecStart = ''
        ${pkgs.pipewire}/bin/pw-loopback \
          --capture-props='node.name=airi_mic_sink node.description="AIRI Virtual Mic (Entrada)" media.class=Audio/Sink audio.channels=1 audio.position=[MONO]' \
          --playback-props='node.name=airi_mic_source node.description="Microfone Virtual da Iru (AIRI)" media.class=Audio/Source audio.channels=1 audio.position=[MONO]'
      '';
      Restart = "on-failure";
      RestartSec = 3;
      NoNewPrivileges = true;
    };
  };

  # Servidor local de bot Minecraft (Mineflayer) em 127.0.0.1:17868.
  # Fica ocioso (~25 MB RAM) até receber mc_connect para entrar no mundo LAN/servidor.
  systemd.user.services.airi-minecraft = {
    description = "AIRI — Bot local de Minecraft (Mineflayer)";
    wantedBy = [ "default.target" ];
    unitConfig.ConditionPathExists = "${config.users.users.Yuhw.home}/.local/share/airi-minecraft/node_modules/mineflayer";
    serviceConfig = {
      ExecStart = "${airiMinecraftServer}/bin/airi-minecraft-server";
      Restart = "on-failure";
      RestartSec = 5;
      Nice = 10;
      MemoryHigh = "512M";
      NoNewPrivileges = true;
      UMask = "0077";
    };
  };
}
