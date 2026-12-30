# nix-conf — NixOS do Yuhw

<p align="center">
  <strong>Configuração NixOS declarativa, modular e personalizada para o <code>yuhw-pc</code>.</strong>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/NixOS-unstable-5277C3?logo=nixos&logoColor=white" alt="NixOS unstable">
  <img src="https://img.shields.io/badge/Nix-Flakes-5277C3?logo=nixos&logoColor=white" alt="Nix Flakes">
  <img src="https://img.shields.io/badge/Host-yuhw--pc-2f80ed" alt="Host yuhw-pc">
  <img src="https://img.shields.io/badge/Desktop-KDE%20%2B%20Umbriel-7d5cff" alt="KDE and Umbriel">
</p>

Este repositório contém todo o sistema NixOS do computador `yuhw-pc`: host,
hardware, módulos, aplicativos, temas, patches, serviços, ferramentas de
gaming e pacotes locais.

## Menu

- [Visão geral](#visão-geral)
- [Como o sistema está hoje](#como-o-sistema-está-hoje)
- [Principais recursos](#principais-recursos)
- [Estrutura do repositório](#estrutura-do-repositório)
- [Usar e atualizar](#usar-e-atualizar)
- [Manutenção](#manutenção)
- [Notas](#notas)

## Visão geral

O sistema usa **Nix Flakes** e uma configuração **NixOS declarativa**. O host
principal é `yuhw-pc`, com módulos separados por área e pacotes locais
construídos dentro do próprio repositório.

A configuração também mantém personalizações específicas do ambiente:

- KDE Plasma 6 como sessão padrão/fallback do SDDM.
- Umbriel/Wayland como sessão alternativa personalizada.
- Kernel CachyOS EAC com Secure Boot.
- Steam, GameMode, Gamescope, Sunshine, emuladores e ferramentas de jogo.
- WinBoat, RemoteApp do Wild OS e aplicativos Windows em janelas KDE.
- OpenCode, Antigravity, Google Drive, Samba, SSH e Caddy.
- Temas, ícones, Waybar, SwayNC, Rofi e scripts próprios.

## Como o sistema está hoje

| Item | Configuração atual |
| --- | --- |
| Host | `yuhw-pc` |
| Arquitetura | `x86_64-linux` |
| CPU | AMD Ryzen 5 3500X |
| Memória | 16 GB |
| GPU | AMD Radeon RX 7600 |
| Sistema | NixOS unstable |
| Gerenciamento | Nix Flakes |
| Desktop padrão | KDE Plasma 6 / SDDM |
| Sessão alternativa | Umbriel / Wayland |
| Kernel | CachyOS EAC v3 |
| Usuário principal | `Yuhw` |
| Estado NixOS | `26.11` |

## Principais recursos

### Desktop e aparência

- Plasma 6, SDDM, KWin, Dolphin, GTK/Qt e Material You.
- Sessão Umbriel com Waybar, SwayNC, Rofi, AWWW, Hyprlock/Swaylock.
- Tema Wild OS Glass, ícones, papéis de parede e cores geradas por pywal.
- Integração com a bandeja, notificações, painel de sistema e rede.

### Sistema e segurança

- Kernel CachyOS EAC v3.
- Secure Boot com `sbctl`, TPM e validação de assinatura.
- Easy Anti-Cheat Linux v2.
- SSH com root bloqueado.
- Firewall, resolved, DNS over TLS e Caddy.
- Samba/WS-DD/Avahi para compartilhamento e descoberta na rede.

### Gaming e streaming

- Steam, Heroic, Lutris, Bottles, ProtonPlus, ProtonTricks e UMU.
- GameMode, Gamescope, MangoHud, vkBasalt e Sunshine.
- Emuladores PS2, PS3, GameCube/Wii, Wii U, DS, N64 e RetroArch.
- Gravação de tela com GPU screen recorder.
- Ajustes de CPU, memória, scheduler, GPU e prioridade de VRAM.

### Apps e integração

- Antigravity CLI web, OpenCode web/API e Caddy na porta 4096.
- Google Drive com montagem `rclone` e backup semanal.
- WinBoat + RemoteApp Wild OS.
- Atualizador do sistema na bandeja.
- Buscador de pacotes Nix.
- MEGAsync, VS Code, Chrome, Kitty, OBS, Remmina, KeePassXC e outros.

## Estrutura do repositório

```text
flake.nix                 # inputs, outputs, packages e host yuhw-pc
flake.lock                # versões bloqueadas das dependências
hosts/
  yuhw-pc/
    default.nix           # configuração principal do host
    hardware-configuration.nix
modules/
  apps/                   # Google Drive, atualizador, buscador, launcher
  boot/                   # EAC/Secure Boot e especialização VFIO arquivada
  desktop/                # KDE/Plasma e Umbriel
  gaming/                 # Steam, GameMode, gravação e ajustes de jogo
pkgs/
  gaming/                 # boosters de cgroup e Plasma
  kde/                    # temas, menus, patches e utilitários KDE
  gtk/                    # tema Wild OS Glass
  kernel/                 # kernel CachyOS não-EAC legado
  nix-updater/            # atualizador Qt da bandeja
  nix-package-browser/    # buscador Qt de pacotes
  wildos-rdp/             # cliente RemoteApp
  winboat/                # WinBoat, picker e wrapper RDP
docs/
  MANUTENCAO.md           # mapa, atualização segura e pontos sensíveis
```

## Usar e atualizar

### Validar

```bash
nix flake check --no-write-lock-file
```

### Avaliar o host

```bash
nix eval --raw .#nixosConfigurations.yuhw-pc.config.system.build.toplevel.drvPath
```

### Construir sem ativar

```bash
sudo nixos-rebuild build --flake .#yuhw-pc
```

### Aplicar

```bash
sudo nixos-rebuild switch --flake .#yuhw-pc
```

### Atualizar inputs

```bash
nix flake update
nix flake check --no-write-lock-file
sudo nixos-rebuild switch --flake .#yuhw-pc
```

> O flake usa o Git para ler arquivos. Arquivos novos precisam estar rastreados
> ou adicionados com `git add -N <arquivo>` antes da avaliação.

## Manutenção

Consulte [docs/MANUTENCAO.md](docs/MANUTENCAO.md) para:

- mapa detalhado do repositório;
- roteiro seguro de atualização;
- patches sensíveis a atualização;
- GPU, monitor e sessão Umbriel;
- tema/pywal, Waybar, SwayNC e bloqueio de tela;
- recuperação e rollback.

## Notas

- A especialização VFIO está arquivada/desativada; o boot normal continua no
  kernel EAC/CachyOS.
- O patch de blur ativo da janela no KWin está desativado para evitar rebuild
  local do KWin a cada atualização.
- O LibreOffice usa um nixpkgs pinado para evitar recompilar a suíte inteira
  quando o unstable muda.
- O Plasma permanece disponível no SDDM como fallback do Umbriel.
