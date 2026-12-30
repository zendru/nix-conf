{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:

let
  userName = "Yuhw";
  hostName = "yuhw-pc";
  homeDirectory = "/home/${userName}";
  repoDirectory = "${homeDirectory}/nix-conf";

  antigravityWebOpen = pkgs.writeShellApplication {
    name = "antigravity-web-open";
    runtimeInputs = with pkgs; [
      coreutils
      gnugrep
      systemd
      xdg-utils
    ];
    text = ''
      if ! systemctl --user is-active --quiet antigravity-web.service; then
        systemctl --user start antigravity-web.service
      fi

      url=""
      for _ in $(seq 1 40); do
        inv="$(systemctl --user show -p InvocationID --value antigravity-web.service 2>/dev/null || true)"
        if [ -n "$inv" ]; then
          url="$(journalctl --user "_SYSTEMD_INVOCATION_ID=$inv" --no-pager -o cat 2>/dev/null \
            | grep -oE 'http://localhost:[0-9]+/#t=[0-9a-f]+' | tail -n 1 || true)"
        fi
        [ -n "$url" ] && break
        sleep 0.25
      done

      if [ -z "$url" ]; then
        echo "Não foi possível obter a URL do antigravity-web.service." >&2
        exit 1
      fi

      if [ "''${1:-}" = "--print" ]; then
        printf '%s\n' "$url"
      else
        exec xdg-open "$url"
      fi
    '';
  };

  antigravityWebDesktop = pkgs.makeDesktopItem {
    name = "antigravity-web";
    desktopName = "Antigravity Web";
    comment = "Abre a interface web do Antigravity (nix-conf) no navegador";
    exec = "antigravity-web-open";
    icon = "applications-internet";
    categories = [ "Development" ];
    terminal = false;
  };

  winboat = pkgs.callPackage ../../pkgs/winboat/winboat.nix { };
  winboatRdp = pkgs.callPackage ../../pkgs/winboat/winboat-rdp.nix {
    wildos-rdp = pkgs.callPackage ../../pkgs/wildos-rdp/wildos-rdp.nix { };
    winboat-picker = pkgs.callPackage ../../pkgs/winboat/winboat-picker.nix { };
  };
in
{
  imports = [
    ./hardware-configuration.nix
    ../../modules/boot/eac.nix
    ../../modules/desktop/kde.nix
    ../../modules/desktop/umbriel.nix
    ../../modules/gaming
    ../../modules/apps/nix-updater.nix
    ../../modules/apps/nix-package-browser.nix
    ../../modules/apps/google-drive.nix
    inputs.nix-cachyos-eac.nixosModules.default
  ];

  nixpkgs = {
    overlays = [
      inputs.nix-cachyos-eac.overlays.default
      # O desktop-entry-lib 3.1 grava "TryExec=<StartupWMClass>" ao salvar um
      # .desktop, sobrescrevendo o TryExec do AppImage. Isso faz o Gear Lever
      # remover o app da lista a cada atualização do AppImage.
      (final: prev: {
        python314 = prev.python314.override {
          packageOverrides = pyself: pysuper: {
            desktop-entry-lib = pysuper.desktop-entry-lib.overridePythonAttrs (old: {
              postPatch = (old.postPatch or "") + ''
                f=$(find . -path '*desktop_entry_lib/__init__.py' | head -n1)
                substituteInPlace "$f" \
                  --replace-fail 'text += f"TryExec={self.StartupWMClass}\n"' \
                                 'text += f"StartupWMClass={self.StartupWMClass}\n"'
              '';
            });
            # O libclang 23 passou a retornar a declaração antecipada de
            # structs com typedef (ex.: fz_pixmap), quebrando o gerador de
            # wrappers do mupdf-1.28.5 (scripts/wrap/parse.py). Usa os bindings
            # Python do clang em LLVM 21, como no nixpkgs anterior.
            clang =
              let
                libclang = prev.llvmPackages_21.libclang;
              in
              pysuper.buildPythonPackage {
                pname = "clang";
                version = libclang.version;
                pyproject = true;

                inherit (libclang) src;

                build-system = [ pysuper.setuptools ];

                postUnpack = ''
                  sourceRoot="$sourceRoot/clang/bindings/python"
                '';

                postPatch = ''
                  cat > pyproject.toml <<'EOF'
                  [build-system]
                  requires = ["setuptools>=42"]
                  build-backend = "setuptools.build_meta"
                  EOF

                  cat > setup.cfg <<'EOF'
                  [metadata]
                  name = clang
                  version = ${libclang.version}

                  [options]
                  packages = clang
                  EOF

                  # set passed libclang for runtime
                  echo 'Config.set_library_path("${prev.lib.getLib libclang}/lib")' >> ./clang/cindex.py
                '';

                nativeCheckInputs = [ pysuper.pytestCheckHook ];

                meta = libclang.meta // {
                  description = "Python bindings for the C language family frontend for LLVM";
                  maintainers = [ ];
                };
              };
          };
        };
      })
      # LibreOffice congelado no nixpkgs pinado em flake.nix
      # (nixpkgs-libreoffice): usa sempre o pacote já cacheado, sem recompilar
      # a cada atualização do unstable.
      (final: prev: {
        libreoffice-qt = inputs.nixpkgs-libreoffice.legacyPackages.x86_64-linux.libreoffice-qt;
      })
      # O menu de contexto da bandeja (SNI) da Waybar abria ancorado no ponteiro,
      # dentro da barra. O patch ancora o menu na borda inferior da barra para
      # ele flutuar abaixo dela. Compila apenas a Waybar (pacote pequeno).
      (final: prev: {
        waybar = prev.waybar.overrideAttrs (old: {
          patches = (old.patches or [ ]) ++ [ ../../pkgs/waybar/tray-menu-below-bar.patch ];
        });
      })
      # O JamesDSP acompanha a paleta própria do Umbriel via
      # ~/.config/umbriel/qt-palette.ini; não lê kdeglobals nem reinicia o DSP.
      (final: prev: {
        jamesdsp = prev.jamesdsp.overrideAttrs (old: {
          patches = (old.patches or [ ]) ++ [ ../../pkgs/jamesdsp/umbriel-live-palette.patch ];
        });
      })
      # Wild OS Glass (blur no KWin só na janela ativa) está desativado enquanto
      # a sessão principal é o Umbriel. Sem o patch, o KWin/Plasma usa o pacote
      # binário do cache do nixpkgs e deixa de compilar (~10 min) a cada
      # atualização do KWin. O Plasma continua funcionando como fallback no
      # SDDM, sem o blur exclusivo da janela ativa. Para reativar, descomente
      # o overlay abaixo; o patch continua em
      # pkgs/kde/kwin-active-blur.patch:
      #
      # (final: prev: {
      #   kdePackages = prev.kdePackages.overrideScope (
      #     kself: ksuper: {
      #       kwin = ksuper.kwin.overrideAttrs (old: {
      #         patches = (old.patches or [ ]) ++ [ ../../pkgs/kde/kwin-active-blur.patch ];
      #       });
      #     }
      #   );
      # })
    ];
    config = {
      allowUnfree = true;
      permittedInsecurePackages = [ "ventoy-1.1.18" ];
    };
  };

  # Nix
  nix.settings = {
    experimental-features = [
      "nix-command"
      "flakes"
    ];
    auto-optimise-store = true;
    fallback = true;
  };

  programs.nh = {
    enable = true;
    clean = {
      enable = true;
      dates = "weekly";
      extraArgs = "--keep-since 7d --keep 5";
    };
  };

  # Bootloader
  boot = {
    loader = {
      systemd-boot = {
        enable = true;
        configurationLimit = 5;
      };
      efi.canTouchEfiVariables = true;
    };
    tmp.useTmpfs = true;
  };

  # Rede
  networking = {
    inherit hostName;
    modemmanager.enable = lib.mkForce false;
    networkmanager = {
      enable = true;
      dns = "systemd-resolved";
      wifi = {
        powersave = false;
        scanRandMacAddress = true;
      };
    };
    # OpenCode web/API acessível pelo celular e outros dispositivos.
    firewall.allowedTCPPorts = [ 4096 ];
  };

  # Servidor SSH: login com senha do usuário; root bloqueado.
  # Para usar apenas chave, adicione-a em ~/.ssh/authorized_keys e mude
  # PasswordAuthentication para false.
  services.openssh = {
    enable = true;
    openFirewall = true;
    settings = {
      PasswordAuthentication = true;
      PermitRootLogin = "no";
    };
  };

  services.resolved = {
    enable = true;
    settings.Resolve = {
      DNS = [
        "1.1.1.1#cloudflare-dns.com"
        "1.0.0.1#cloudflare-dns.com"
        "2606:4700:4700::1111#cloudflare-dns.com"
        "2606:4700:4700::1001#cloudflare-dns.com"
        "9.9.9.9#dns.quad9.net"
        "149.112.112.112#dns.quad9.net"
        "2620:fe::fe#dns.quad9.net"
        "2620:fe::9#dns.quad9.net"
      ];
      FallbackDNS = [
        "1.1.1.1#cloudflare-dns.com"
        "9.9.9.9#dns.quad9.net"
      ];
      Domains = [ "~." ];
      DNSSEC = "allow-downgrade";
      DNSOverTLS = "opportunistic";
    };
  };

  # Localização e fuso horário
  time.timeZone = "America/Belem";
  i18n.defaultLocale = "pt_BR.UTF-8";
  console.keyMap = "br-abnt2";

  # Hardware: Ryzen 5 3500X + 16 GB RAM + RX 7600
  hardware = {
    enableRedistributableFirmware = true;
    graphics = {
      enable = true;
      enable32Bit = true;
    };
    bluetooth = {
      enable = true;
      powerOnBoot = true;
    };
  };

  zramSwap = {
    enable = true;
    memoryPercent = 100;
    algorithm = "zstd";
  };

  # Áudio
  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    pulse.enable = true;
    alsa = {
      enable = true;
      support32Bit = true;
    };
  };

  services.samba = {
    enable = true;
    openFirewall = true;
    settings = {
      global = {
        "server string" = hostName;
        "netbios name" = hostName;
        "security" = "user";
        "map to guest" = "never";
      };
      Dados = {
        path = "${homeDirectory}/Downloads/";
        browseable = "yes";
        "read only" = "no";
        "guest ok" = "no";
        "valid users" = userName;
        "create mask" = "0664";
        "directory mask" = "0775";
      };
    };
  };

  # Descoberta pelo Windows (Rede)
  services.samba-wsdd = {
    enable = true;
    openFirewall = true;
  };

  # Descoberta na rede local (Linux/Mac/Android)
  services.avahi = {
    enable = true;
    nssmdns4 = true;
    openFirewall = true;
    settings.publish = {
      "disable-publishing" = false;
      "disable-user-service-publishing" = false;
      "publish-addresses" = true;
      "publish-domain" = true;
    };
  };

  # Impressão (CUPS) e digitalização (SANE)
  services.printing.enable = true;
  hardware.sane.enable = true;

  # Smartcards/tokens (certificado digital A3)
  services.pcscd.enable = true;

  # Usuário
  users.users.${userName} = {
    isNormalUser = true;
    description = userName;
    linger = true;
    extraGroups = [
      "wheel"
      "networkmanager"
      "gamemode"
      "libvirtd"
      "docker"
      "uinput"
      "input"
    ];
  };

  # Pacotes básicos do sistema
  environment.systemPackages = with pkgs; [
    # Sistema e diagnóstico
    btop
    fastfetch
    cpu-x
    gnome-disk-utility
    bash-completion
    starship
    wget
    git
    nixfmt
    distrobox
    distroshelf
    mission-center

    # Desktop / apps
    (google-chrome.override { commandLineArgs = "--password-store=kwallet6"; })
    vscode
    opencode
    opencode-desktop
    kitty
    geany
    equibop
    fluxer-bin
    remmina
    obs-studio
    jamesdsp
    zapzap
    megasync
    gearlever
    qbittorrent
    localsend
    keepassxc
    antigravity-cli
    antigravityWebOpen
    antigravityWebDesktop

    # GUI do Tailscale (troca de conta/tailnet, exit nodes, bandeja)
    ktailctl

    # Arquivos e terminal
    _7zz
    fzf
    zoxide
    bat
    eza
    fd
    trash-cli

    # Virtualização e containers
    # WinBoat do nixpkgs com patches locais no passthrough USB, no parser QMP
    # e no ajuste VFIO legado (a especialização windows-vfio está arquivada).
    winboat
    # Cliente RemoteApp do Wild OS para abrir apps do Windows do WinBoat em
    # janelas nativas do KDE (experimental; usa o Windows já instalado do
    # WinBoat e lê porta/credenciais de ~/.winboat em tempo de execução).
    winboatRdp

    # Ferramentas USB
    ventoy
    woeusb-ng
  ];

  # Antigravity CLI web UI (--hub) sempre ativa em localhost:4400 na pasta nix-conf.
  # Fica só em loopback (sem porta no firewall) porque cada início gera um token
  # de acesso (#t=...) impresso no journal; use `antigravity-web-open` ou o atalho
  # "Antigravity Web" no menu para abrir direto com o token atual.
  systemd.user.services.antigravity-web = {
    description = "Antigravity CLI web server (nix-conf)";
    wantedBy = [ "default.target" ];
    path = [
      "/run/current-system/sw"
      "/run/wrappers"
    ];
    serviceConfig = {
      WorkingDirectory = repoDirectory;
      ExecStart = "${pkgs.antigravity-cli}/bin/agy --hub --hub-port 4400 --add-dir ${repoDirectory}";
      Restart = "always";
      RestartSec = 3;
    };
  };

  # OpenCode web/API sempre ativo, inclusive sem sessão gráfica aberta.
  # O Caddy expõe a porta 4096 e remove o desafio Basic Auth que fazia o
  # navegador do celular abrir o popup nativo em vez da tela de conexão.
  systemd.user.services.opencode-web = {
    description = "OpenCode web server";
    wantedBy = [ "default.target" ];
    serviceConfig = {
      ExecStartPre = [
        "${pkgs.opencode}/bin/opencode service stop"
        "${pkgs.opencode}/bin/opencode service set hostname 127.0.0.1"
        "${pkgs.opencode}/bin/opencode service set port 49374"
      ];
      ExecStart = "${pkgs.opencode}/bin/opencode serve --service";
      Restart = "always";
      RestartSec = 3;
    };
  };

  services.caddy = {
    enable = true;
    virtualHosts.opencode = {
      hostName = "http://:4096";
      logFormat = "output discard";
      extraConfig = ''
        reverse_proxy 127.0.0.1:49374 {
          header_down -WWW-Authenticate
          flush_interval -1
        }
      '';
    };
  };

  # O unit gerencia o MEGA nas duas sessões, inclusive se o app gravar um
  # atalho próprio em ~/.config/autostart.
  systemd.user.services."app-megasync@autostart".enable = false;
  systemd.user.services.megasync = {
    description = "MEGAsync";
    wantedBy = [ "graphical-session.target" ];
    partOf = [ "graphical-session.target" ];
    after = [ "graphical-session.target" ];
    serviceConfig = {
      ExecStart = "${pkgs.megasync}/bin/megasync";
      Restart = "on-failure";
      RestartSec = 5;
    };
  };

  # Virtualização e containers
  virtualisation = {
    waydroid.enable = true;
    libvirtd.enable = true;
    spiceUSBRedirection.enable = true;
    # Docker também é usado pelo WinBoat (pacote em systemPackages).
    docker.enable = true;
  };

  # Interface gráfica para o libvirt/QEMU
  programs.virt-manager.enable = true;

  programs.appimage = {
    enable = true;
    binfmt = true;
    package = pkgs.appimage-run.override {
      extraPkgs =
        pkgs: with pkgs; [
          lz4
          freetype
          fontconfig
          harfbuzz
          expat
          dav1d
          libva
          libgbm
          libpulseaudio
          libxkbcommon
          wayland
          libGL
          vulkan-loader
          ffmpeg
          gcc-unwrapped.lib
          webkitgtk_4_1
          libsoup_3
          gtk3
          glib-networking
          python3
          gnutls

        ];
    };
  };

  system.stateVersion = "26.11";
}
