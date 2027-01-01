# AIRI (Iru) — Pasta Declarativa (`pkgs/airi/`)

Todo o código e empacotamento da AIRI no `nix-conf` fica isolado nesta pasta + no módulo NixOS `modules/apps/airi.nix`.

## Arquivos no Git (`nix-conf`)
- `modules/apps/airi.nix`: módulo NixOS com todos os serviços (`airi-voice`, `airi-vision`, `airi-ydotool`, `airi-virtual-mic`, `airi-minecraft`) e o binário `airi-mcp-server`.
- `pkgs/airi/airi.nix`: pacote da AIRI 0.17.2 (AppImage + patches).
- `pkgs/airi/customize.py`: patches cirúrgicos do `app.asar` (monitor esquerdo, MCP direct, fala PT-BR, timeout).
- `pkgs/airi/mcp-server.py`: servidor MCP `wildos-local` (visão, OCR/cliques `dotool`, janelas, `game_input`, `speak_to_mic` e banco SQLite de memória).
- `pkgs/airi/voice-server.py` + `voice-kokoro.py`: TTS Kokoro (`jf_alpha`) + STT Whisper `large-v3-turbo` (Vulkan RX 5500 XT).
- `pkgs/airi/vision-server.py`: Qwen3-VL-4B sob demanda (Vulkan RX 5500 XT).
- `pkgs/airi/minecraft-bot.mjs`: bot Mineflayer local (`127.0.0.1:17868`).

## Dados Persistentes (Backup automático no Google Drive)
Fora do Git, sincronizados por `google-drive-backup.timer` (`pkgs/google-drive/backup-filter.txt`):
- `~/.local/share/airi/memory.db` — **Banco SQLite exclusivo da AIRI** (modo WAL + FTS5, permissão `0600`, portável para qualquer IA futura).
- `~/.config/ai.moeru.airi/` — configurações da AIRI, cards, histórico e `mcp.json`.
- `~/.local/share/airi-voice/` — modelos Kokoro (`.onnx`/`.bin`), Whisper e `token`.
- `~/.local/share/airi-vision/` — `model.gguf` e `mmproj.gguf`.
- `~/.local/share/airi-minecraft/package.json` — dependências do bot (`npm install` reinstala `node_modules`).

## Como remontar em um PC novo / após formatação
1. Restaurar do Google Drive (`gdrive:Backup-yuhw-pc/home`):
   - `~/.local/share/airi/` (contém `memory.db`)
   - `~/.config/ai.moeru.airi/`
   - `~/.local/share/airi-voice/` e `~/.local/share/airi-vision/`
   - `~/.local/share/airi-minecraft/package.json` (e rodar `npm install` dentro dessa pasta)
2. Clonar o `nix-conf` e rodar `sudo nixos-rebuild switch --flake ~/nix-conf#yuhw-pc`.
