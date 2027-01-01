# Manutenção e atualizações — yuhw-pc

Este arquivo reúne o mapa das personalizações, os pontos que costumam
precisar de ajuste em atualizações e o roteiro seguro para atualizar o sistema.

## Estrutura

```text
flake.nix                    # inputs: nixpkgs, chaotic, nix-cachyos-eac, twintaillauncher, nixpkgs-libreoffice (pin)
hosts/yuhw-pc/default.nix    # configuração da máquina, overlays e pacotes do sistema
hosts/yuhw-pc/hardware-configuration.nix  # gerado; não editar à mão
modules/boot/eac.nix         # kernel EAC/CachyOS e Secure Boot
modules/boot/vfio.nix        # (arquivado/desativado) especialização windows-vfio e kernel não-EAC
modules/desktop/kde.nix      # Plasma (fallback no SDDM), KWin, tema GTK, Material You, utilitários KDE
modules/desktop/umbriel.nix  # sessão Umbriel (Wayland): configs, scripts wildos-*, pacotes e env da sessão
modules/gaming/default.nix   # Steam/Heroic/Bottles, gravação, jogos, Waydroid
modules/apps/nix-updater.nix # autostart do atualizador na bandeja
modules/apps/nix-package-browser.nix  # atalho/lançador do buscador de pacotes
modules/apps/google-drive.nix  # montagem do Google Drive (rclone) e backup da home
pkgs/google-drive/           # filtro de exclusão do backup da home
pkgs/umbriel/                # config.toml, waybar/swaync/rofi, templates CSS/RASI e scripts wildos-*
pkgs/kde/                    # pacotes, patches e temas do KDE/KWin/Dolphin
pkgs/gtk/                    # tema GTK Wild OS Glass (adw-gtk3 + CSS)
pkgs/gaming/                 # dmemcg-booster, kcgroups-dmemcg e plasma-foreground-booster
pkgs/kernel/                 # kernel CachyOS não-EAC (usado na especialização VFIO)
pkgs/winboat/                # wrapper WinBoat + picker (winboat-rdp)
pkgs/wildos-rdp/             # cliente RemoteApp do Wild OS (wildos-rdp)
pkgs/nix-updater/            # app Qt da bandeja (atualizador do sistema)
pkgs/nix-package-browser/    # buscador Qt de pacotes (nixpkgs/chaotic/flakes)
```

## Roteiro seguro para atualizar

1. Verifique o estado do git (o flake ignora arquivos não rastreados!):

   ```bash
   git status --short
   ```

   Arquivo novo usado pela configuração precisa de `git add -N <arquivo>`
   (ou `git add`) antes do rebuild, senão o Nix falha com
   `Path '...' in the repository ... is not tracked by Git`.

2. Atualize só quando quiser testar a nova versão:

   ```bash
   nix flake update
   ```

3. Valide a avaliação antes de compilar:

   ```bash
   nix eval --raw .#nixosConfigurations.yuhw-pc.config.system.build.toplevel.drvPath
   ```

4. Construa sem ativar (opcional, mas recomendado em atualização grande):

   ```bash
   sudo nixos-rebuild build --flake .#yuhw-pc
   ```

   Hoje o patch do KWin está desativado e o LibreOffice está fixado num
   nixpkgs pinado (veja abaixo), então KWin/Plasma e LibreOffice vêm do cache
   e o build costuma ser rápido. Se reativar o patch do KWin, ele volta a ser
   compilado localmente (~10–12 min) quando a versão do KWin mudar.

5. Ative e reinicie/logout quando houver mudança no KWin:

   ```bash
   sudo nixos-rebuild switch --flake .#yuhw-pc
   ```

   Em update do nixpkgs, valide também `umbriel config validate` e teste a
   sessão Umbriel; o Plasma continua no SDDM como fallback se algo do WM ou
   dos scripts quebrar.

6. Se der problema, o sistema antigo continua no boot (systemd-boot mantém
   5 gerações) ou use `sudo nixos-rebuild switch --rollback`.

## Pontos sensíveis a atualização

### Patch do KWin (blur + janela ativa / tela cheia)

- Arquivo: `pkgs/kde/kwin-active-blur.patch`
- O overlay que aplica o patch em `hosts/yuhw-pc/default.nix`
  (`kdePackages.kwin.overrideAttrs`) está **comentado/desativado** enquanto a
  sessão principal é o Umbriel: assim o KWin/Plasma usa o binário cacheado
  do nixpkgs e não compila (~10 min) a cada update. O Plasma continua
  funcionando como fallback no SDDM, só sem o blur exclusivo da janela ativa.
  Para reativar, descomente o bloco do overlay (e espere a compilação local).
- O que ele faz:
  - `blur.cpp`: aplica blur na janela normal **ativa** mesmo quando o cliente
    não pede blur ao KWin; janelas inativas ficam só transparentes.
  - `window.cpp`: deixa 100% opacas janelas em fullscreen, maximizadas ou
    cobrindo o monitor inteiro (tela cheia em janela/borderless).
- Em update do KWin/Plasma, `blur.cpp` ou `window.cpp` podem mudar e o patch
  pode não aplicar. O build falha antes de ativar; o sistema atual não quebra.
  Para atualizar o patch: ajuste o diff contra o novo source do KWin e valide
  com o build do KWin (o mesmo comando do rebuild já valida).
- Emergência: mantenha o bloco do overlay `kdePackages = ... kwin ...`
  comentado em `hosts/yuhw-pc/default.nix` (ou desative `blurEnabled=false` em
  `~/.config/kwinrc`). O KWin fica no pacote padrão do nixpkgs.

### GPU única (RX 7600)

- A **RX 5500 XT foi removida do PC**. O sistema agora tem só a **RX 7600**
  (`1002:7480`). Não há mais forçação de GPU global (`DRI_PRIME`,
  `MESA_VK_DEVICE_SELECT`), nem `KWIN_DRM_DEVICES`, nem symlinks udev
  `rx7600`/`rx5500`: KWin/Plasma, Umbriel, Vulkan e Mesa detectam a única
  GPU sozinhos.
- O **GPU Launcher** está **desativado/arquivado**: os arquivos continuam em
  `pkgs/gpu-launcher/` e `modules/apps/gpu-launcher.nix`, mas o módulo não é
  mais importado em `hosts/yuhw-pc/default.nix` (não é instalado no sistema).
  A escolha salva por app continua em `~/.config/gpu-launcher/state.ini`.
- Para conferir a GPU do KWin depois do login/reboot:
  ```bash
  qdbus org.kde.KWin /KWin supportInformation | grep 'OpenGL renderer'
  ```
  Deve mostrar `AMD Radeon RX 7600`.
- O endereço PCI pode mudar se a placa for movida de slot; nesse caso ajuste
  o `GpuSpec` `rx7600` em `pkgs/gpu-launcher/gpu-launcher.cpp` (agora o
  caminho real é `/dev/dri/by-path/pci-0000:08:00.0-render`, `renderD128`).

### Jogos no Umbriel

- O `HDMI-A-1` está em **1920×1080 a 75 Hz**. O scanout direto fica
  permitido para clientes compatíveis em tela cheia. O monitor atual não
  anuncia VRR (`vrr_capable=0`); Adaptive-Sync e tearing ficam desligados.
- Jogos Wayland identificados como `game`, IDs `steam_app_*`, Gamescope e
  executáveis Wine/Proton ficam opacos e sem blur. Use `Mod+F` para tela
  cheia; `umbriel outputs --json` mostra se o scanout direto foi aceito.
  O teste com `vkcube` usa a RX 7600 via RADV; não mede FPS de um jogo.
- Para ativar o GameMode na Steam, use `gamemoderun %command%` nas opções
  de inicialização do jogo. O perfil `performance` do power-profiles-daemon
  é mantido pela unit `wildos-game-performance-hold.service` e liberado
  quando o último jogo sai do GameMode. Confira com `gamemoded -s` e
  `powerprofilesctl list-holds`. O scheduler `scx_lavd` já roda em modo
  automático. O booster de VRAM da janela em foco usa APIs do Plasma e só
  inicia no Plasma; o suporte dmem comum fica no módulo de jogos.

### Sessão Umbriel (Wayland) — Wild OS Glass

O Umbriel é a sessão padrão do SDDM, com barra, menus e tema próprios. O
Plasma Wayland continua disponível como fallback no seletor do SDDM. Para
alternar no mesmo usuário, encerre a sessão atual e escolha a outra no SDDM.

- **GPU e monitor**
  - Só existe a RX 7600; `modules/desktop/umbriel.nix` **não define mais**
    `WLR_DRM_DEVICES` nem `WLR_RENDER_DRM_DEVICE` (o wlroots/umbrielfx
    detectam a GPU sozinhos). Antes o caminho by-path `0000:0a:00.0`
    apontava para a topologia antiga e derrubava o Umbriel depois que a
    5500 XT saiu.
  - O único monitor conectado é o **HDMI-A-1** (o conector do monitor que
    antes era HDMI-A-2 mudou de nome com a GPU única): `1920x1080@75`,
    posição `[0, 0]`, `focus_at_startup = true`, scale `1.0`;
    `xwayland_primary_output = "HDMI-A-1"`. Não existe mais seção
    `[output."HDMI-A-2"]` nem posição negativa.
  - Conferir ao vivo: `umbriel outputs` (ou `umbriel outputs --json`).
  - Se algum dia outra GPU for adicionada, aí sim voltar a configurar
    `WLR_DRM_DEVICES`/`KWIN_DRM_DEVICES` (e o GPU Launcher).
- **Arquivos de configuração**
  - `pkgs/umbriel/config.toml` → `/etc/xdg/umbriel/config.toml` (`layout`,
    aparência/blur, outputs, keybinds, autostart, env, `[include.optional]`
    de `~/.config/umbriel/colors.toml`).
  - `pkgs/umbriel/waybar-config.json` → `/etc/xdg/waybar/config`;
    `pkgs/umbriel/swaync-config.json` → `/etc/xdg/wildos/swaync-config.json`;
    `pkgs/umbriel/rofi-config.rasi` → `/etc/xdg/rofi/config.rasi`.
  - `pkgs/umbriel/templates/{waybar-style.css,rofi-wildos.rasi,swaync.css}`
    são renderizados com `renderTemplate` (paleta padrão antes do pywal) para
    `/etc/xdg/...` e também expostos como `.in` para o `wildos-theme`.
  - Os scripts `pkgs/umbriel/scripts/wildos-*.sh` usam `writeShellApplication`
    (em geral via `mkTool`). Declare comandos novos em `runtimeInputs`.
    O build também roda shellcheck nos scripts.
- **Foco e opacidade**
  - `input.focus.follows_mouse = "sloppy"` muda o foco ao entrar em outra
    janela. O foco por teclado continua até o mouse se mover; passar sobre
    uma flutuante não a levanta. Para usar só clique/teclado, troque por `"off"`.
  - Janelas comuns sem foco ficam a 90% com desfoque. As regras preservam
    100% para maximização, tela cheia, Picture-in-Picture, conteúdo Wayland
    `game`/`video`, players, Gamescope, `steam_app_*` e IDs terminados em
    `.exe` (inclui programas Wine). Painéis e menus de camada ficam de fora.
  - O Umbriel 1.1.0 separa `fullscreen` (`Mod+F`) de `windowed_fullscreen`
    (`Mod+Alt+F`). `wildosUmbriel` em `modules/desktop/umbriel.nix` estende
    `opaque_fullscreen` aos dois. Ao atualizar o compositor, confira
    `View::effectiveOpacity` e `View::setWindowedFullscreen` e remova o ajuste
    se o upstream já cobrir esse caso. Mudanças no binário exigem novo login.
- **Tema/pywal**
  - `wildos-theme` (chamado com `--ensure` no autostart) lê o wallpaper atual
    (`~/.config/wildos/wallpaper`), roda
    `wal` e gera cores para Waybar (`~/.config/wildos/waybar.css`), rofi
    (`~/.config/wildos/rofi.rasi`), SwayNC (`~/.config/wildos/swaync.css`),
    kitty (`~/.config/kitty/material-you-umbriel.conf`), GTK 3/4
    (`~/.config/gtk-3.0|4.0/material-you-umbriel.css`), Qt5/Qt6 (`pywal.conf`),
    a paleta Qt isolada do Umbriel (`~/.config/umbriel/qt-palette.ini`),
    Umbriel (`~/.config/umbriel/colors.toml`) e os temas `WildOS-Papirus`
    e `WildOS-Breeze` em `~/.local/share/icons/`. O `wildos-icon-picker restore`
    sincroniza a escolha salva em `~/.config/wildos/icon-theme` com GTK,
    GSettings e qt5ct/qt6ct, sem escrever em `kdeglobals`. O `wildos-rofi` lê
    a mesma escolha. Sem escolha
    salva, o padrão é `WildOS-Papirus`. Para alternar use `Mod+Shift+I`.
    Quando o accent do pywal não contrasta com o fundo, o script ajusta a
    luminosidade mantendo a cor de origem como referência.
  - Em troca de wallpaper (`wildos-wallpaper-pick`), o picker grava
    `~/.config/wildos/wallpaper` e aplica o `swaybg` **primeiro**, em um
    serviço systemd transiente próprio (`wildos-detach` + `wildos-wallpaper`);
    o `wildos-wallpaper` encerra instâncias antigas tanto de `swaybg` quanto
    de `.swaybg-wrapped` (wrapper do Nix) antes de subir a nova. Só depois
    roda o `wildos-theme --force`, que aplica primeiro as cores rápidas
    (CSS/GTK/Qt/Umbriel/kitty). A Waybar observa `waybar.css` com
    `reload_style_on_change`, mantendo o host da bandeja ativo. O script
    aplica o CSS do SwayNC com
    `swaync-client -rs` e reinicia `xdg-desktop-portal-gtk.service` para os
    diálogos GTK/Electron. O unit `umbriel-polkit-agent` mantém o agente
    Polkit GTK vinculado ao ciclo da sessão; o agente relê o CSS antes de
    abrir cada diálogo, sem precisar reiniciar a cada wallpaper. Em seguida
    `scripts/wildos-icons.py` recolore
    as pastas padrão do Papirus-Dark, preservando variantes explícitas,
    e os SVGs `ColorScheme-Accent` do Breeze escuro. O ícone `org.kde.dolphin`
    acompanha o accent no Rofi e na Waybar: o seletor gera
    `~/.config/wildos/dolphin-<hash>.svg` e troca a URL no CSS (o GTK guarda
    imagens CSS pelo caminho), atualizando a pasta ao mudar tema ou wallpaper.
    O accent também é injetado em `workbench.colorCustomizations` do VSCode
    (`~/.config/Code/User/settings.json`, preservando as demais chaves) via
    `wildos-vscode`; o VSCode recarrega o tema ao vivo. O mesmo accent é
    injetado num bloco entre marcadores `wildos-equibop` no
    `~/.config/equibop/settings/quickCss.css` (`wildos-equibop`, preservando
    o CSS fora dos marcadores e atualizado ao trocar o wallpaper), então
    funciona por cima de qualquer tema do Equibop/Equicord. A camada
    `wildos-glass.css` (com os hovers do GTK3) é reinstalada do Nix Store a
    cada tema, então continua válida independente da cor do wallpaper.
    Os ícones de terminal e de rede da Waybar também usam o accent (a rede
    desconectada continua em `@URGENT@`). O CSS já é renderizado com o ícone
    versionado gerado por `wildos-icons --dolphin`, então a pasta muda junto
    com o terminal. Os apps Qt próprios (`nix-updater-tray` e
    `nix-package-browser`) observam `~/.config/umbriel/` e reaplicam a paleta
    `qt-palette.ini` ao vivo. O JamesDSP observa o mesmo arquivo e reaplica
    tema/paleta sem reiniciar o processamento de áudio. No Umbriel, o estilo
    Breeze com paleta padrão usa Fusion para os controles seguirem a cor
    do wallpaper. O patch só atua com
    `XDG_CURRENT_DESKTOP=umbriel`; no Plasma o app conserva o comportamento
    original. O Haruna é Kirigami/KColorScheme: no Umbriel um patch o faz
    ler `qt-palette.ini` (formato `Colors:*` do KDE) ao vivo, sem passar
    por `kdeglobals`; no Plasma ele continua seguindo o esquema do KDE. A
    paleta do qt5ct/qt6ct usa todos os papéis de `QPalette` (incluindo
    `PlaceholderText` e `Accent` no Qt 6); listas curtas fazem o qt6ct
    descartar a paleta inteira.
    No Breeze, as ações têm prioridade
    sobre nomes parciais de aplicativos (ex.: `go-previous` antes de `go`).
    `wildos-icon-picker refresh` atualiza o CSS sem reiniciar a Waybar nem
    sinalizar o KIconLoader do Plasma. A geração usa a cor e os caminhos da
    Nix Store como chave de cache e troca a pasta pronta com `mv --exchange`.
  - As miniaturas do picker ficam em `~/.cache/wildos/wallpaper-thumbs`, com
    hashes do caminho relativo calculados em lote (aceita vírgula/pipe/espaços
    sem quebrar o `icon` do Rofi). O picker destaca o wallpaper atual. Ele e
    o menu de apps têm barra de rolagem.
- **Bloqueio de tela (`wildos-lock`)**
  - `wildos-idle` (15 min), `before-sleep`, o menu de energia e os atalhos
    `Mod+Ctrl+L` / `Mod+Shift+L` chamam `wildos-lock` em vez de `swaylock`
    direto.
  - Ele usa o wallpaper atual (`~/.config/wildos/wallpaper`) e as cores
    do pywal (`~/.cache/wal/colors.json`) no anel,
    texto e layout; o indicador fica sempre visível e centralizado em cada
    monitor, com layout do teclado (`--show-keyboard-layout`) e contagem de
    tentativas erradas.
- **Waybar, SwayNC e bandeja**
  - `umbriel-tray-watcher.service` ativa `statusnotifierwatcher` no kded6
    antes da Waybar, MEGAsync e Sunshine. Assim o registro sobrevive à
    recarga da barra e os apps conseguem criar seus ícones no boot.
    Itens passivos, como o KDE Connect desconectado, continuam visíveis
    com o ícone atenuado. O MEGA está desativado após a migração para o Drive.
    O script também salva e recupera itens ausentes via `busctl` se o
    responsável pelo registro mudar. Evite desativar o watcher no `kded5rc`.
  - `pkgs/waybar/tray-registration-race.patch` conecta os sinais SNI antes
    de registrar o host e busca uma lista atualizada depois da resposta.
    Evita perder apps (como Sunshine) registrados entre a criação do proxy
    e a conclusão do registro; recarregar a barra apenas mascarava a corrida.
  - Umbriel usa `QT_QPA_PLATFORMTHEME=umbriel`, a paleta própria em
    `~/.config/umbriel/qt-palette.ini` e o unit Polkit GTK. Não altera
    `kdeglobals`, não injeta diretórios XDG temporários nem usa hooks de
    accent do Plasma. O serviço de cores GTK do KDE só executa em
    `XDG_CURRENT_DESKTOP=KDE`; SwayNC, awww e o Polkit GTK são do Umbriel.
    No logout do Umbriel, o serviço limpa as variáveis de tema que publicou no
    systemd e no D-Bus. A troca do platform theme entra no próximo login.
  - O indicador do OpenCode usa a sessão principal ativa mais recente ou,
    sem atividade, a última atualizada. A variante aparece no tooltip.
    OpenCode, Mixer, Atalhos, Espaços e Desligar são abertos pela Central.
    O botão de áudio da barra alterna o mudo e a rolagem ajusta o volume. Na Central,
    **Pegar cor** copia a cor da tela em hexadecimal.
  - `wildos-panel system` e `wildos-panel network` abrem os painéis GTK
    da Waybar (`pkgs/umbriel/panel/`). Fecham com Esc, × ou clique fora.
    O painel Sistema lê psutil e sysfs a cada segundo, guarda até 60
    amostras em memória e mostra o uso de `/` na aba Discos. Os volumes
    locais montados aparecem nos detalhes. O painel de rede usa libnm
    para listar interfaces, IPs, gateway e DNS. Selecione uma interface
    para copiar o primeiro IPv4 (ou IPv6 se não houver IPv4). Remmina
    fica nesse painel e **Conexões** abre o editor do NetworkManager.
    Ambos leem as cores do Umbriel ao abrir e encerram a coleta ao fechar.
  - O ícone do clipboard fica entre rede e Caffeine na Waybar.
    O clipboard comum é preservado por `wl-clip-persist` até 32 MiB por
    seleção. `Mod+Shift+V` abre o histórico do `cliphist`.
  - Reinicie Waybar/SwayNC manualmente com
    `umbriel msg spawn wildos-waybar` / `umbriel msg spawn wildos-swaync`.
  - O SwayNC usa o config próprio em `/etc/xdg/wildos/swaync-config.json` e o
    CSS do pywal em `~/.config/wildos/swaync.css` (fallback
    `/etc/xdg/wildos/swaync.css`). O `systemd.user.services.swaync` em
    `modules/desktop/umbriel.nix` sobrescreve o unit do pacote e executa
    `wildos-swaync --daemon`; assim tanto o autostart quanto a ativação via
    D-Bus (ex.: `swaync-client -swb` da Waybar) sempre carregam o tema Wild OS,
    em vez de o `swaync.service` padrão subir sem argumentos. O comando sem
    `--daemon` apenas faz `systemctl --user start swaync.service`.
  - Os botões do painel usam `wildos-detach <nome> <comando>`, que inicia um
    serviço transiente de usuário fora do cgroup do `swaync.service`; assim
    um crash/restart do SwayNC não mata picker, tema nem `swaybg`. O toggle
    de Bluetooth usa `wildos-bluetooth toggle|status` (evita `sh -c` com
    aspas aninhadas no JSON do SwayNC, que gerava `EOF inesperado`).
  - O CSS do SwayNC zera fundo/borda/sombra de `notificationwindow` e
    `blankwindow` (senão o tema GTK base desenhava uma linha de 1px ao redor
    da janela de notificações flutuantes, aparecendo no topo ao chegar uma
    notificação). O menu de contexto da bandeja (SNI) é estilizado em
    `#tray menu`/`menuitem` em `waybar-style.css` (cantos arredondados de
    20px, cores do pywal; a janela popup do GtkMenu também é deixada
    transparente para os cantos não ficarem quadrados) e posicionado 8px
    abaixo da barra (descolado, flutuando) pelo patch
    `pkgs/waybar/tray-menu-below-bar.patch` (antes o GTK ancorava o menu no
    ponteiro, dentro da barra).
  - O `wildos-theme` grava `~/.config/wildos/theme.templates` com o hash dos
    `.in` instalados; se um rebuild mudar os templates, o `--ensure` do boot
    regenera `waybar.css`, `rofi.rasi` e `swaync.css` mesmo com o wallpaper
    inalterado (sem rodar `wal` de novo).
- **KWallet/Chrome**
  - O portal do Umbriel usa `org.freedesktop.impl.portal.Secret = [ "kwallet" ]`
    (veja `modules/desktop/umbriel.nix`) e o autostart chama
    `pam_kwallet_init`; o Chrome é iniciado com
    `--password-store=kwallet6` em `hosts/yuhw-pc/default.nix`.
  - `ksecretd` pode logar `Failed to register with host portal ... Connection
    already associated with an application ID` no boot; é inofensivo enquanto
    `org.freedesktop.secrets` e o Chaveiro funcionam.
- **Pontos sensíveis em update do Umbriel**
  - O pacote `umbriel` vem do nixpkgs unstable, então `nix flake update` muda
    o WM junto com o resto. O WM é novo e pode mudar chaves do
    `config.toml`, nomes de ações de keybind ou módulos da Waybar
    (`umbriel/workspaces`, `umbriel/window`).
  - Valide antes de depender da sessão nova:
    `umbriel config validate` (ele lê `/etc/xdg/umbriel/config.toml`).
    Depois do login, `umbriel outputs` confirma monitores/refresh.
  - Se algo visual/script quebrar após atualizar, o Plasma continua no SDDM
    como fallback; ajuste em `pkgs/umbriel/` (config, templates ou scripts)
    não afeta o boot. Erros de sintaxe nos scripts são pegos no build pelo
    shellcheck.
  - O patch do KWin está desativado hoje (overlay comentado em
    `hosts/yuhw-pc/default.nix`). Se for reativado, lembre que o Plasma faz
    parte do closure: se o patch parar de aplicar num update do KWin, o
    rebuild inteiro falha antes de ativar (veja a seção do patch do KWin).

### Overlays do nixpkgs em `hosts/yuhw-pc/default.nix`

- `desktop-entry-lib`: corrige `TryExec` para AppImages (Gear Lever).
- `python314.clang`: usa libclang do LLVM 21 para mupdf 1.28.5.
- `libreoffice-qt`: vem do input `nixpkgs-libreoffice` em `flake.nix`, um
  nixpkgs pinado numa revisão específica (hoje `c4761e97`, de 2026-12-28) em
  vez do unstable. Isso evita compilar a suíte inteira (~3 h) quando o
  unstable muda Qt/KDE/boost/etc. antes de o cache do Hydra ter a nova versão.
  Para atualizar o LibreOffice no futuro, troque manualmente a revisão em
  `flake.nix` (o `nix flake update` não move esse pin) e confira se o pacote
  está no cache antes de rebuildar. O `follows` do nixpkgs principal é
  omitido de propósito; com o tempo o LibreOffice pode carregar versões
  próprias de algumas bibliotecas, mas todas vindas do cache.
- `waybar`: aplica `pkgs/waybar/tray-menu-below-bar.patch`, que ancora o menu
  da bandeja (SNI) na borda inferior da barra em vez do ponteiro. Compila só a
  Waybar (pacote pequeno); se um update do nixpkgs mexer em
  `src/modules/sni/item.cpp`, ajuste/remova o patch. O patch
  `tray-registration-race.patch` também altera `sni/host.cpp` e `host.hpp`.
- Se o nixpkgs corrigir upstream ou mudar esses arquivos, o `postPatch` pode
  falhar. É só remover o override correspondente ou ajustar o patch.

### Realtek: caixinha traseira e fone frontal independentes

- O firmware `indep_hp=yes` mantém os PCMs 0 (caixinha) e 2 (fone)
  separados no perfil Pro Audio. Não depender de `card2`: localizar pelo
  PCI `0000:0c:00.4`.
- A regra udev inicializa o mixer; `wildos-realtek-audio.service` de usuário
  aguarda a placa e os dois sinks no login, reaplica o desmute depois da
  inicialização dos perfis e seleciona a caixinha como padrão. Mantém os
  volumes salvos e não altera o microfone padrão.
- No ALSA, `Front` é a saída **traseira**, e `Headphone` é o fone frontal.
  Conferir `Front` mesmo quando o sink do PipeWire não estiver mudo.
- Nomes e prioridades estão declarados em
  `services.pipewire.wireplumber.extraConfig."54-realtek-independent"`.
- Diagnóstico após boot:
  `journalctl --user -b -u wildos-realtek-audio.service` e
  `systemctl --user status wildos-realtek-audio.service`.

### Tema GTK / Material You do Plasma

No Umbriel, GTK e Qt são gerados pelo `wildos-theme` (pywal). No Plasma,
Qt segue o esquema/ícones do KDE e GTK segue o Material You do Plasma.
O GTK só carrega um `gtk.css` por usuário: cada sessão seleciona seus
imports ao entrar, preservando o CSS adicional. A paleta de cada uma é
armazenada separadamente. O SDDM conserva o próprio tema, com a cópia do
wallpaper do Plasma; o Umbriel não usa essa cópia.

- No primeiro login do Plasma, se `kdeglobals` ainda trouxer
  `WildOSPywal` ou os ícones `WildOS-Papirus`/`WildOS-Breeze` legados, o
  serviço salva uma cópia em `~/.local/state/wildos/` e volta ao Breeze
  escuro nesses campos. O Material You volta a seguir o wallpaper do Plasma.
- `~/.config/kitty/kitty.conf` usa
  `globinclude material-you-${XDG_CURRENT_DESKTOP}.conf`; as cores do
  terminal são escolhidas ao abrir o Kitty. VSCode e Equibop continuam
  compartilhando suas preferências de aplicativo entre os dois logins,
  assim como áudio, KWallet e KDE Connect.

- `pkgs/gtk/wildos-glass-*.css`: camada visual sobre `adw-gtk3`.
  No GTK3, o hover cobre botões de barra/ícone, itens de menu, abas, trilhos
  de navegação, linhas de árvore/listas (ex.: virt-manager) e check/radio.
- `pkgs/kde/kde-material-you-gtk.sh`: lê o JSON em
  `/tmp/kde-material-you-colors-$USER.json`, gera
  `~/.config/gtk-3.0/material-you-plasma.css`, `gtk-4.0/material-you-plasma.css`,
  `colors.css`, `wildos-glass.css` e `~/.config/kitty/material-you-KDE.conf`.
- `pkgs/kde/kde-gtk-colors-reassert.sh`: serviço que reaplica o bloco quando
  o `gtkconfig` do KDE sobrescreve `colors.css`/`gtk.css`.
- Se as cores do GTK pararem de acompanhar o wallpaper:
  - `journalctl --user -u kde-gtk-colors-reassert -n 50`
  - verifique se `kde-material-you-colors` ainda gera o JSON e se as chaves
    `schemes.dark.*` continuam iguais;
  - rode `/run/current-system/sw/bin/kde-material-you-gtk` manualmente.
- Se o `adw-gtk3` mudar seletores CSS, o visual pode ficar levemente
  diferente; ajuste só os CSS em `pkgs/gtk/`, sem risco de boot.

### Tema/janela (coisas que vivem no home, fora do git)

Estas configurações são do usuário e não são recriadas pelo rebuild. Se
reinstalar o sistema ou perder o home, recrie (ou regenere, onde indicado):

- **Estado Wild OS/Umbriel (gerado em runtime):**
  - `~/.config/wildos/wallpaper` (wallpaper escolhido), `theme.wallpaper`,
    `waybar.css`, `rofi.rasi`, `swaync.css` (gerados pelo `wildos-theme`),
    `icon-theme` (escolha do seletor de ícones) e
    `~/.cache/wildos/wallpaper-thumbs` (miniaturas do picker, nomeadas por
    hash do caminho relativo do wallpaper).
  - `~/.cache/wal/colors.json` (paleta do pywal).
  - `~/.config/umbriel/colors.toml` e `qt-palette.ini` (cores do Umbriel,
    geradas pelo `wildos-theme`; a primeira é incluída pelo `config.toml` via
    `[include.optional]` e a segunda também serve de esquema KColorScheme
    para o Haruna no Umbriel).
  - `~/.local/share/icons/WildOS-{Papirus,Breeze}` (temas recoloridos),
     `~/.config/gtk-3.0/material-you-umbriel.css`, `~/.config/gtk-4.0/material-you-umbriel.css`,
     `~/.config/kitty/material-you-umbriel.conf`, `~/.config/qt5ct/pywal.conf`,
    `~/.config/qt6ct/pywal.conf`. Umbriel não altera
    `~/.local/share/color-schemes` nem `~/.config/kdeglobals`, reservados ao
    Plasma.
  - `~/.config/autostart/jdsp-gui.desktop` (autostart do JamesDSP em modo
    tray, apontando para `/run/current-system/sw/bin/jamesdsp --tray`).
  - `~/.config/pipewire/pipewire.conf.d/99-echo-cancel.conf`: WebRTC AEC em
    `monitor.mode`, referência no monitor do sink ALSA e fonte
    `wildos-echo-cancel-source` como microfone padrão; evita que áudio de
    vídeos/WhatsApp volte para a chamada.
  - Presets JamesDSP em `~/.config/jamesdsp/presets/`: `fone.conf` (música/
    imersivo) e `fone-call.conf` (neutro para chamadas, sem convolver/HRTF).
    `preset_rules.json` aponta para `alsa_card.pci-0000_0a_00.4` (ALC887).
- `~/.config/kwinrulesrc`:
  - regra prioritária `Videos 100% opacos` para Haruna/mpv/VLC/Celluloid/
    Totem/SMPlayer/Kodi (`opacityactive=100`, `opacityinactive=100`);
  - regra global `Wild OS Glass transparente`: `opacityactive=96`,
    `opacityinactive=84`, `types=1`; `Order=2,1`.
- `~/.config/kwinrc`:
  - `[Plugins] blurEnabled=true` (e `translucencyEnabled=false`);
  - `[Effect-blur] BlurStrength=15`;
  - `[org.kde.kdecoration2] library=org.kde.kwin.aurorae`,
    `theme=wildosglass`.
- Decoração Wild OS Glass: `pkgs/kde/wildos-window-decoration/`.
- WinBoat/Wild OS: credenciais e config ficam em `~/.winboat` (nada secreto
  no repositório); atalhos/ícones em `~/.local/share/winboat-rdp`.
  - `pkgs/winboat/winboat.nix` aplica dois patches no app do nixpkgs:
    - `winboat-usb-qmp.patch`: o `device_add` de USB usava `id: "vid:pid"`,
      que o QEMU rejeita (id precisa começar com letra e não pode ter `:`);
      o erro só saía no console e o log ainda mostrava `QMPAddDevice`. O
      patch troca por `usb-<vid>-<pid>` e também lê o QMP em linhas JSON
      completas (evita o erro de parse quando uma resposta grande vem
      dividida em chunks TCP).
    - `winboat-vfio-gpu.patch`: antes de `docker compose up` sincroniza o
      compose com o host. Se `/sys/bus/pci/devices/0000:07:00.0/driver` for
      `vfio-pci` (boot `windows-vfio`), adiciona `/dev/vfio/vfio`, os
      `/dev/vfio/<grupo>` da GPU/áudio e em `ARGUMENTS` um
      `pcie-root-port` (`id=rp1`, `pcie.0` endereço `0x6`) com a GPU e o
      áudio no mesmo slot/multifunção:
      `-device vfio-pci,host=07:00.0,bus=rp1,addr=0x0,multifunction=on[,romfile=/storage/rx5500xt.rom]`
      e `-device vfio-pci,host=07:00.1,bus=rp1,addr=0x0.1`. O `romfile` só
      é incluído se existir `~/winboat/rx5500xt.rom` (montado no container
      como `/storage/rx5500xt.rom`). Também define `VGA: none` quando a GPU
      está ativa (sem GPU virtual concorrente). No boot normal (driver
      `amdgpu`), remove o root port, essas entradas de VFIO e a chave `VGA`
      (volta o padrão do WinBoat/VirtIO para VNC/RDP). O botão Iniciar usa
      `compose("up")` em vez de `container("start")` para recriar o container
      quando o compose muda.
      - **Por que o root port:** com a GPU direto no barramento raiz do q35,
        o driver AMD no Windows falhava no `StartDevice` com
        `DxgKrnl` evento 457 / `0xC0000001` (Código 43), tanto no driver
        novo quanto no antigo. Atrás de um `pcie-root-port` (GPU+áudio em
        multifunção) o driver inicia normalmente; os dispositivos antigos
        ficam como `CM_PROB_PHANTOM` no Device Manager e podem ser ignorados.
      - **VBIOS:** `~/winboat/rx5500xt.rom` é o VBIOS extraído da RX 5500 XT
        (58.880 bytes, validado); precisa continuar existindo nesse caminho
        para o `romfile` ser adicionado.
    - Ao atualizar o WinBoat/nixpkgs, revisar os patches no fonte.
  - GPUs e boot (histórico — a RX 5500 XT foi removida do PC em 29/12/2026 e
    a especialização `windows-vfio` foi desativada/arquivada: o módulo
    `modules/boot/vfio.nix` não é mais importado no host): a máquina tinha
    duas placas:
    - **RX 7600** (`1002:7480` + áudio `1002:ab30`) em `0a:00.0/0a:00.1`,
      slot de cima em x16, `boot_vga=1`; é a GPU principal do KDE/Linux no
      boot normal (`modules/boot/eac.nix`, kernel CachyOS EAC padrão).
    - **RX 5500 XT** (`1002:7340` + áudio `1002:ab38`) em `07:00.0/07:00.1`;
      no boot normal fica no `amdgpu` (pode dirigir o monitor ligado nela).
  - Passthrough da RX 5500 XT: existe uma **segunda entrada no systemd-boot**
    chamada `NixOS ... (windows-vfio)`, gerada pela especialização
    `specialisation.windows-vfio` em `modules/boot/vfio.nix`. Ela usa o kernel
    padrão não-EAC do CachyOS (`pkgs/kernel/linux-cachyos.nix`, versão
    `7.4.0-6`, com `CONFIG_PCI_ACS_OVERRIDE=y`), carrega `vfio`/`vfio_pci`
    no initrd, vincula `1002:7340,1002:ab38` ao `vfio-pci` e passa
    `pcie_acs_override=downstream,multifunction` para isolar os dispositivos
    do grupo 14 do chipset. O boot normal continua no kernel EAC, com
    Secure Boot/`lockdown=integrity`; a especialização remove só
    `lockdown=integrity` e `module.sig_enforce=1`.
  - O `vmlinuz` do kernel CachyOS não-EAC não vem assinado; o
    `boot.loader.systemd-boot.extraInstallCommands` assina a cópia em
    `/boot/EFI/nixos/<store>-bzImage.efi` com a chave `db` local do sbctl
    (`/var/lib/sbctl/keys/db/db.key` + `db.pem`) de forma idempotente.
    Se as chaves do sbctl forem recriadas/rotacionadas, refaça o rebuild
    para reassinar.
  - Uso: reinicie e escolha a entrada `(windows-vfio)`; confirme com
    `ls -l /sys/bus/pci/devices/0000:07:00.*/driver` (deve mostrar
    `vfio-pci`, não `amdgpu`), abra o WinBoat e inicie a VM (ele recria o
    container com a GPU). O driver AMD no Windows deve iniciar sem Código 43
    (instância PCI nova atrás do root port, ex. `...\4&...&0&0030`; as
    instâncias antigas `...\3&11583659&0&20` ficam phantom). O monitor
    ligado na 5500 XT passa a ser saída do Windows. No boot normal, o
    WinBoat remove o VFIO do compose e a 5500 XT volta ao `amdgpu`/KDE.
    Mouse/teclado no monitor físico ainda precisam ser resolvidos (segundo
    conjunto USB via passthrough ou software KVM tipo Input Leap).
  - `pcie_acs_override` enfraquece o isolamento IOMMU (aceitável neste
    setup doméstico); se a 5500 XT continuar no mesmo grupo de outros
    dispositivos, revisar os parâmetros/bind antes de usar a VM.
- Overrides locais dos menus do Dolphin: `~/.local/share/kio/servicemenus/`.

### Pacotes fixados em commits

- `pkgs/wildos-rdp/wildos-rdp.nix`: `fetchgit` no rev `e92658a` + patch
  local `wildos-rdp-nixos.patch` (deadlock Qt 6.12 e `--exit-when-idle`).
  Só muda se você atualizar o rev; ao atualizar, o patch pode precisar ajuste.
- `pkgs/kde/dolphin-convert-to.nix`: `fetchzip` fixo + patches locais
  (`mov` e `gpu-tray`). Mesma regra: só quebra se o pin for atualizado ou se
  o nixpkgs/derivação mudar.
- `pkgs/winboat/winboat-picker.nix`: C++ simples com Qt6Widgets; se o WinBoat
  mudar o formato de `~/.winboat` ou da API do guest, ajustar
  `winboat-rdp.sh`, não o picker.
- `pkgs/kde/wildos-window-decoration`: QML KDecoration3; se o KWin mudar a
  API de decoração, pode exigir ajuste visual.

## Atualizador na bandeja (`nix-updater-tray`)

- Pacote: `pkgs/nix-updater/` (Qt6 Widgets) e módulo `modules/apps/nix-updater.nix`.
- O serviço de usuário `nix-updater-tray.service` inicia com `--tray` no
  `graphical-session.target`. Sem essa opção, o atalho **Atualizador do
  sistema** abre a mesma janela da bandeja via socket local do Qt.
- Comportamento:
  - verifica atualizações ao iniciar e a cada 6 h, rodando `nix flake update`
    numa cópia temporária de `flake.nix`/`flake.lock` (não mexe no repo);
  - mostra ícone laranja/notificação na bandeja quando há atualização;
  - clique esquerdo abre a janela; clique direito oferece abrir, verificar
    ou sair. Fechar a janela mantém o serviço e o progresso na bandeja;
  - **Verificar** compara as revisões e mostra erros de consulta.
    **Rebuild** aplica só a configuração local. Ambas as ações que alteram
    o sistema exigem confirmação; a senha é solicitada pelo Polkit;
  - **Atualizar e aplicar** salva uma cópia de `flake.lock` em
    `~/.local/state/nix-updater-tray/flake.lock.<data-hora>`, roda
    `nix flake update` no repo (como seu
    usuário) e depois `/run/wrappers/bin/pkexec nixos-rebuild switch --flake
    /home/Yuhw/nix-conf#yuhw-pc` (senha no diálogo do polkit, sem terminal;
    precisa ser o wrapper setuid em `/run/wrappers/bin/pkexec`, não o binário
    de `/run/current-system/sw/bin/pkexec`).
  - o log fica em `~/.local/state/nix-updater-tray/last.log`. Se o switch
    falhar ou for cancelado, o lock atualizado pode permanecer no repositório.
    Revise o log e use **Rebuild** para tentar novamente sem atualizar os inputs.
- Se o `flake.lock` estiver com dono root (por causa de `sudo nix flake
  update`), o passo de atualização do lock pelo tray falha; rode
  `sudo chown Yuhw:users ~/nix-conf/flake.lock` ou continue usando
  `nix flake update` normal.

## Buscador de pacotes (`nix-package-browser`)

- App Qt: `pkgs/nix-package-browser/` e módulo `modules/apps/nix-package-browser.nix`
  (aparece no menu como **Pacotes Nix**).
- Fontes indexadas: **nixpkgs unstable**, **chaotic (Nyx)**, inputs do
  `flake.lock` que expõem `packages.x86_64-linux` (twintaillauncher,
  nix-cachyos-eac) e os pacotes do próprio flake `nix-conf`.
- `Ctrl+F` foca a busca. Combine termos ou cole `pkgs.<atributo>` ou
  `nixpkgs#<atributo>`. Nomes exatos aparecem primeiro. Cada fonte tem
  seu próprio filtro e os resultados são paginados de 100 em 100.
  Use a lista ao lado de **Copiar** para escolher o atributo ou um único
  comando (`nix shell`, `nix profile add`, `nix-shell -p` ou trecho NixOS).
- Índice em `~/.cache/nix-package-browser/index.json`, com fingerprint do
  `flake.lock`; quando o lock muda o app regenera em segundo plano (leva ~2–3
  min por causa do `nix search` do nixpkgs) e continua usando o índice antigo
  até terminar. O botão **Atualizar índice** força a regeneração.
- Os pacotes do flake local também estão expostos em `flake.nix`
  (`nix shell .#nix-package-browser`, `.#winboat-rdp`, `.#wildos-rdp`,
  `.#nix-updater-tray`, `.#winboat-picker`).

## Google Drive (rclone): montagem e backup da home

- Módulo: `modules/apps/google-drive.nix`; filtro do backup em
  `pkgs/google-drive/backup-filter.txt`.
- Pacote `rclone` e comando `google-drive-backup` em
  `environment.systemPackages`.
- **Autenticação (uma vez, manual):** rode `rclone config` e crie o remote
  chamado exatamente **`gdrive`** (tipo `drive`, scope `drive`/completo). O
  token fica em `~/.config/rclone/rclone.conf` (fora do Nix e fora do
  backup). Sem esse remote os serviços ficam parados/silenciosos.
- **Montagem no KDE/Dolphin:** `systemd.user.services.google-drive-mount`
  monta `gdrive:` em `~/GoogleDrive` com `--vfs-cache-mode full`
  (cache em `~/.cache/rclone`, limite 8 GiB). O atalho **Google Drive** no
  painel de lugares do Dolphin fica em
  `~/.local/share/user-places.xbel` (arquivo do home, não recriado pelo
  rebuild). Depois de configurar o remote:
  `systemctl --user restart google-drive-mount.service`.
- **Backup da home:** `systemd.user.services.google-drive-backup` +
  `systemd.user.timers.google-drive-backup` (semanal, domingo às 03:00, com
  `Persistent=true`). O serviço envia notificações desktop via `notify-send`
  de **Backup iniciado** e **Backup finalizado** (ou **Backup falhou**).
  O comando `google-drive-backup` também pode ser rodado
  à mão; usa `rclone copy` (não apaga no Drive o que for removido localmente)
  de `~/` para `gdrive:Backup-yuhw-pc/home`, com `--filter-from` do filtro:
  - exclui `.cache`, lixeira, caches genéricos de apps (Chrome/Electron),
    `MEGA` (já sincronizado pelo MEGAsync), `GoogleDrive` (evita recursão),
    `.config/rclone` (token OAuth), `Games`, `winboat` (imagem de 40 GiB da
    VM) e o runtime/jogos baixados da Steam — mantendo `userdata`,
    `compatdata` e configs da Steam;
  - o restante da home (configs, documentos, mídias, saves, `nix-conf`, etc.)
    vai inteiro. Para incluir algo excluído, edite o filtro no repo e faça
    rebuild.
- **Compartilhar arquivo pelo Dolphin (link expira em 1 dia):** botão direito
  em um arquivo/pasta dentro de `~/GoogleDrive` → **Google Drive → Copiar link
  público (expira em 1 dia)** (plugin `KFileItemAction/Plugin`
  `pkgs/google-drive/google-drive-action.*`, que só aparece quando todos os
  itens selecionados estão dentro de `~/GoogleDrive`). O `google-drive-share`
  (`pkgs/google-drive/google-drive-share.py`) cria o link com `rclone link`,
  copia para a área de transferência (`wl-copy`) e registra a permissão em
  `~/.local/state/google-drive-share/links.json`; o timer
  `google-drive-unshare` (a cada 15 min) revoga a permissão `anyone/reader`
  pela API do Drive após 24 h. O Google Drive não aceita `expirationTime` em
  permissão `anyone`, por isso a revogação é local — se o PC ficar desligado,
  o link só é revogado quando ele ligar de novo (e o token OAuth precisa
  continuar válido; publique o app OAuth para não expirar em 7 dias).
- **Restaurar em outro PC:** instale/configure o remote `gdrive`, feche os
  apps e rode
  `rclone copy gdrive:Backup-yuhw-pc/home/ /home/Yuhw/ --create-empty-src-dirs`.
- Logs: `journalctl --user -u google-drive-mount -f` e
  `journalctl --user -u google-drive-backup -n 100 --no-pager`.

## Comandos úteis de verificação

```bash
# Avaliar configuração sem construir
nix eval --raw .#nixosConfigurations.yuhw-pc.config.system.build.toplevel.drvPath

# Conferir a especialização windows-vfio (kernel e parâmetros)
nix eval --raw .#nixosConfigurations.yuhw-pc.config.specialisation.windows-vfio.configuration.boot.kernelPackages.kernel.modDirVersion
nix eval --json .#nixosConfigurations.yuhw-pc.config.specialisation.windows-vfio.configuration.boot.kernelParams

# Depois de reiniciar na entrada (windows-vfio), conferir o bind da 5500 XT
ls -l /sys/bus/pci/devices/0000:07:00.0/driver /sys/bus/pci/devices/0000:07:00.1/driver  # vfio-pci
ls -l /dev/vfio/
for d in /sys/bus/pci/devices/0000:07:00.*; do
  echo "$d -> driver $(basename "$(readlink -f "$d/driver")") grupo $(basename "$(readlink -f "$d/iommu_group")")"
done

# Validar scripts extraídos
bash -n pkgs/kde/kde-material-you-gtk.sh pkgs/kde/kde-gtk-colors-reassert.sh
bash -n pkgs/umbriel/scripts/*.sh

# Validar config do Umbriel e ver monitores/refresh ao vivo
umbriel config validate
umbriel outputs

# Formatar/checar Nix
nixfmt --check modules/desktop/kde.nix modules/boot/eac.nix modules/boot/vfio.nix modules/gaming/default.nix modules/apps/*.nix hosts/yuhw-pc/default.nix flake.nix

# Aplicar mudanças de KWin sem reboot (o binário em execução só muda em login/reboot)
qdbus org.kde.KWin /KWin reconfigure
```

---

### AIRI (Iru) — Assistente local com voz e MCP

Configuração declarativa em `modules/apps/airi.nix` e `pkgs/airi/`:

- **App (`pkgs/airi/airi.nix` + `customize.py`)**: AppImage do AIRI 0.17.2 com customização do canal bilíngue (`PT-BR § JP` na fala) e posicionamento no monitor esquerdo (`wildos-airi`, atalho `Mod+Alt+A` e botões na Waybar).
- **Voz local (`airi-voice.service`, `127.0.0.1:17864`)**: servidor HTTP multi-thread (`pkgs/airi/voice-server.py` + `voice-kokoro.py`) usando Kokoro ONNX (`pf_dora.bin` PT-BR + `jf_alpha.bin` JP), EQ via `ffmpeg-headless` e STT via `whisper-cpp` (`ggml-small-q5_1.bin`). Todas as dependências Python/Nix (`numpy`, `onnxruntime`, `phonemizer`, `pyopenjtalk`, `espeak-ng`, `whisper-cpp`, `ffmpeg`) são declaradas no NixOS e imunes ao GC; apenas os modelos e o `token` ficam em `~/.local/share/airi-voice/`.
- **MCP local (`airi-mcp-server`, `pkgs/airi/mcp-server.py`)**: expõe data/hora, status do sistema, mídia, volume, clipboard, notificações e OCR de tela (`grim` + `tesseract` `por+eng`), referenciado em `~/.config/ai.moeru.airi/mcp.json` como `/run/current-system/sw/bin/airi-mcp-server`.

- **Visão local (`airi-vision.service`)**: `Qwen3-VL-4B-Instruct` (`Q4_K_M` + `mmproj` em `~/.local/share/airi-vision/`) via `llama-cpp-vulkan` travado na RX 5500 XT (`1002:7340!`), escutando sob demanda em `127.0.0.1:17865` com descarregamento automático após 5 min ocioso (0 MB VRAM em repouso). Exposto pra Iru via MCP `see_screen` e `desktop_windows` em modo `direct`.
