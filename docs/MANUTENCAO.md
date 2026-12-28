# Manutenção e atualizações — yuhw-pc

Este arquivo reúne o mapa das personalizações, os pontos que costumam
precisar de ajuste em atualizações e o roteiro seguro para atualizar o sistema.

## Estrutura

```text
flake.nix                    # inputs: nixpkgs, chaotic, nix-cachyos-eac, twintaillauncher
hosts/yuhw-pc/default.nix    # configuração da máquina, overlays e pacotes do sistema
hosts/yuhw-pc/hardware-configuration.nix  # gerado; não editar à mão
modules/boot/eac.nix         # kernel EAC/CachyOS e Secure Boot
modules/boot/vfio.nix        # especialização windows-vfio e kernel não-EAC
modules/desktop/kde.nix      # Plasma, SDDM, tema GTK, Material You, utilitários KDE
modules/gaming/default.nix   # Steam/Heroic/Bottles, gravação, jogos, Waydroid
modules/apps/nix-updater.nix # autostart do atualizador na bandeja
modules/apps/nix-package-browser.nix  # atalho/lançador do buscador de pacotes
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

   O KWin com patch é compilado localmente quando a versão do KWin muda.
   Isso leva cerca de 10–12 min nesta máquina; o resto costuma vir do cache.

5. Ative e reinicie/logout quando houver mudança no KWin:

   ```bash
   sudo nixos-rebuild switch --flake .#yuhw-pc
   ```

6. Se der problema, o sistema antigo continua no boot (systemd-boot mantém
   5 gerações) ou use `sudo nixos-rebuild switch --rollback`.

## Pontos sensíveis a atualização

### Patch do KWin (blur + janela ativa / tela cheia)

- Arquivo: `pkgs/kde/kwin-active-blur.patch`
- Aplicado pelo overlay em `hosts/yuhw-pc/default.nix`
  (`kdePackages.kwin.overrideAttrs`).
- O que ele faz:
  - `blur.cpp`: aplica blur na janela normal **ativa** mesmo quando o cliente
    não pede blur ao KWin; janelas inativas ficam só transparentes.
  - `window.cpp`: deixa 100% opacas janelas em fullscreen, maximizadas ou
    cobrindo o monitor inteiro (tela cheia em janela/borderless).
- Em update do KWin/Plasma, `blur.cpp` ou `window.cpp` podem mudar e o patch
  pode não aplicar. O build falha antes de ativar; o sistema atual não quebra.
  Para atualizar o patch: ajuste o diff contra o novo source do KWin e valide
  com o build do KWin (o mesmo comando do rebuild já valida).
- Emergência: remova o bloco do overlay `kdePackages = ... kwin ...` em
  `hosts/yuhw-pc/default.nix` (ou desative `blurEnabled=false` em
  `~/.config/kwinrc`). O KWin volta ao pacote padrão do nixpkgs.

### GPU primária do KWin

- `modules/desktop/kde.nix` define `KWIN_DRM_DEVICES=/dev/dri/rx7600:/dev/dri/rx5500`:
  a RX 7600 (primeira/primária) e a RX 5500 XT (secundária) são encontradas por
  symlinks estáveis criados via udev pelo ID PCI (`1002:7480` e `1002:7340`),
  independentes do número `cardN`/`renderD*`.
- Não usar `by-path/pci-0000:0a:00.0-card` aqui: o KWin separa a lista por `:`
  e quebra os caminhos (foi o que deixou o greeter do SDDM sem saída/tela preta).
- Também não confiar em `/dev/dri/card2:/dev/dri/card1`: a numeração muda
  conforme o boot. No boot normal a RX 7600 é `card2`; no `windows-vfio` (onde
  a RX 5500 XT fica no `vfio-pci`) a RX 7600 é `card0`. Com os symlinks udev o
  KWin acha a RX 7600 nos dois casos; no `windows-vfio` o symlink `rx5500`
  simplesmente não existe e é ignorado.
- Sem isso o KWin pegava a RX 5500 XT (`card1`) como compositora, mesmo com a
  tela principal na RX 7600.
- Depois de mudar a regra udev, conferir os links:
  ```bash
  ls -l /dev/dri/rx7600 /dev/dri/rx5500
  ```
- Para conferir depois do login/reboot:
  ```bash
  qdbus org.kde.KWin /KWin supportInformation | grep 'OpenGL renderer'
  ```
  Deve mostrar `AMD Radeon RX 7600`.
- Para mudar a ordem no futuro, altere o `KWIN_DRM_DEVICES` (primeiro caminho
  = GPU primária); não precisa trocar cabos HDMI.

### Overlays do nixpkgs em `hosts/yuhw-pc/default.nix`

- `desktop-entry-lib`: corrige `TryExec` para AppImages (Gear Lever).
- `python314.clang`: usa libclang do LLVM 21 para mupdf 1.28.5.
- Se o nixpkgs corrigir upstream ou mudar esses arquivos, o `postPatch` pode
  falhar. É só remover o override correspondente ou ajustar o patch.

### Tema GTK / Material You

- `pkgs/gtk/wildos-glass-*.css`: camada visual sobre `adw-gtk3`.
- `pkgs/kde/kde-material-you-gtk.sh`: lê o JSON em
  `/tmp/kde-material-you-colors-$USER.json`, gera
  `~/.config/gtk-3.0/material-you.css`, `gtk-4.0/material-you.css`,
  `colors.css`, `wildos-glass.css` e paleta do kitty.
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
reinstalar o sistema ou perder o home, recrie:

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
  - GPUs e boot: a máquina tem duas placas:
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
- Serviço de usuário: `systemd.user.services.nix-updater-tray` (autostart em
  `graphical-session.target`).
- Comportamento:
  - verifica atualizações ao iniciar e a cada 6 h, rodando `nix flake update`
    numa cópia temporária de `flake.nix`/`flake.lock` (não mexe no repo);
  - mostra ícone laranja/notificação na bandeja quando há atualização;
  - **botão direito** no ícone abre o menu com: **Atualizar sistema agora**,
    **Verificar atualizações**, **Ver último log**, **Sair** (no Wayland o
    clique esquerdo não abre o menu popup);
  - **Atualizar sistema agora** roda `nix flake update` no repo (como seu
    usuário) e depois `/run/wrappers/bin/pkexec nixos-rebuild switch --flake
    /home/Yuhw/nix-conf#yuhw-pc` (senha no diálogo do polkit, sem terminal;
    precisa ser o wrapper setuid em `/run/wrappers/bin/pkexec`, não o binário
    de `/run/current-system/sw/bin/pkexec`).
  - o log fica em `~/.local/state/nix-updater-tray/last.log`.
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
- Busca por nome/atributo/descrição, filtro por fonte; ao selecionar mostra
  origem, versão, descrição e comandos prontos para copiar (`nix shell`,
  `nix profile add`, `nix-shell -p` e snippet `pkgs.<attr>`).
- Índice em `~/.cache/nix-package-browser/index.json`, com fingerprint do
  `flake.lock`; quando o lock muda o app regenera em segundo plano (leva ~2–3
  min por causa do `nix search` do nixpkgs) e continua usando o índice antigo
  até terminar. O botão **Atualizar índice** força a regeneração.
- Os pacotes do flake local também estão expostos em `flake.nix`
  (`nix shell .#nix-package-browser`, `.#winboat-rdp`, `.#wildos-rdp`,
  `.#nix-updater-tray`, `.#winboat-picker`).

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

# Formatar/checar Nix
nixfmt --check modules/desktop/kde.nix modules/boot/eac.nix modules/boot/vfio.nix modules/gaming/default.nix modules/apps/*.nix hosts/yuhw-pc/default.nix flake.nix

# Aplicar mudanças de KWin sem reboot (o binário em execução só muda em login/reboot)
qdbus org.kde.KWin /KWin reconfigure
```
