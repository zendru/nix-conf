{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:

{
  imports = [
    ./hardware-configuration.nix
    ../../modules/boot/eac.nix
    ../../modules/boot/vfio.nix
    ../../modules/desktop/kde.nix
    ../../modules/desktop/umbriel.nix
    ../../modules/gaming
    ../../modules/apps/nix-updater.nix
    ../../modules/apps/nix-package-browser.nix
    ../../modules/apps/gpu-launcher.nix
    inputs.nix-cachyos-eac.nixosModules.default
  ];

  nixpkgs = {
    overlays = [
      inputs.nix-cachyos-eac.overlays.default
      # desktop-entry-lib 3.1 grava "TryExec=<StartupWMClass>" ao salvar um
      # .desktop, sobrescrevendo o TryExec do AppImage. Com isso o Gear Lever
      # some com o app da lista a cada atualização do AppImage.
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
      # Wild OS Glass: blur no KWin só na janela ativa (janelas inativas
      # continuam apenas transparentes).
      (final: prev: {
        kdePackages = prev.kdePackages.overrideScope (
          kself: ksuper: {
            kwin = ksuper.kwin.overrideAttrs (old: {
              patches = (old.patches or [ ]) ++ [ ../../pkgs/kde/kwin-active-blur.patch ];
            });
          }
        );
      })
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

  # Network
  networking = {
    hostName = "yuhw-pc";
    modemmanager.enable = lib.mkForce false;
    networkmanager = {
      enable = true;
      dns = "systemd-resolved";
      wifi = {
        powersave = false;
        scanRandMacAddress = true;
      };
    };
    # OpenCode web/API acessível pelo celular e outros dispositivos
    firewall.allowedTCPPorts = [ 4096 ];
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

  # Locale & TimeZone (adjust if needed)
  time.timeZone = "America/Belem";
  i18n.defaultLocale = "pt_BR.UTF-8";
  console.keyMap = "br-abnt2";

  # Hardware: Ryzen 5 3500X + 16GB RAM + RX 7600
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

  # Audio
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
        "server string" = "yuhw-pc";
        "netbios name" = "yuhw-pc";
        "security" = "user";
        "map to guest" = "never";
      };
      Dados = {
        path = "/home/Yuhw/Downloads/";
        browseable = "yes";
        "read only" = "no";
        "guest ok" = "no";
        "valid users" = "Yuhw";
        "create mask" = "0664";
        "directory mask" = "0775";
      };
    };
  };

  # Aparece no Windows (Rede)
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

  # User
  users.users.Yuhw = {
    isNormalUser = true;
    description = "Yuhw";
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

  # Basic system packages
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
    # WinBoat do nixpkgs com patch local no passthrough USB e no parser QMP.
    (pkgs.callPackage ../../pkgs/winboat/winboat.nix { })
    # Cliente RemoteApp do Wild OS para abrir apps do Windows do WinBoat em
    # janelas nativas do KDE (experimental; usa o Windows já instalado do
    # WinBoat e lê porta/credenciais de ~/.winboat em tempo de execução).
    (pkgs.callPackage ../../pkgs/winboat/winboat-rdp.nix {
      wildos-rdp = pkgs.callPackage ../../pkgs/wildos-rdp/wildos-rdp.nix { };
      winboat-picker = pkgs.callPackage ../../pkgs/winboat/winboat-picker.nix { };
    })

    # Ferramentas USB
    ventoy
    woeusb-ng
  ];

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

  # MEGA (sincronização) — sobe junto com a sessão gráfica do KDE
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
