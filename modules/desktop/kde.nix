{ pkgs, ... }:

let
  # Tema do SDDM (Breeze) com o mesmo papel de parede do desktop.
  sddmTheme = pkgs.callPackage ../../pkgs/kde/sddm-breeze-material-you.nix { };
  # Tema GTK "Wild OS Glass" (base adw-gtk3 + camada de vidro azulada que
  # segue a paleta Material You do wallpaper).
  wildosGlass = pkgs.callPackage ../../pkgs/gtk/wildos-glass.nix { };
  # Decoração de janela do KWin no mesmo estilo (título escuro, botões
  # redondos com chevron/X).
  wildosDecoration = pkgs.callPackage ../../pkgs/kde/wildos-window-decoration.nix { };

  # O kded/gtkconfig do KDE reescreve colors.css com as cores do Breeze quando
  # o esquema muda, apagando o bloco do kde-material-you-gtk. Este serviço
  # observa colors.css/gtk.css e reaplica o bloco quando ele some.
  gtkColorsReassert = pkgs.writeShellApplication {
    name = "kde-gtk-colors-reassert";
    runtimeInputs = with pkgs; [
      bash
      coreutils
      gnugrep
      inotify-tools
      procps
    ];
    text = builtins.readFile ../../pkgs/kde/kde-gtk-colors-reassert.sh;
  };

  # Gera a paleta GTK/kitty a partir do JSON do kde-material-you-colors.
  kdeMaterialYouGtk = pkgs.writeShellApplication {
    name = "kde-material-you-gtk";
    runtimeInputs = with pkgs; [
      jq
      gawk
      coreutils
      procps
    ];
    text = builtins.replaceStrings [ "@WILDOS_GLASS@" ] [ "${wildosGlass}" ] (
      builtins.readFile ../../pkgs/kde/kde-material-you-gtk.sh
    );
  };
in
{
  # KDE Plasma 6 (Wayland)
  services = {
    displayManager = {
      sddm = {
        enable = true;
        wayland.enable = true;
        theme = "${sddmTheme}/share/sddm/themes/breeze-material-you";
      };
      autoLogin = {
        enable = false;
        user = "Yuhw";
      };
    };
    desktopManager.plasma6.enable = true;
    flatpak.enable = true;
  };

  # O usuário sddm não enxerga o home; mantém uma cópia legível do wallpaper
  # atual do Plasma em /var/lib/sddm. Um path unit atualiza quando o
  # wallpaper muda nas configurações do KDE.
  systemd.services.sddm-wallpaper = {
    wantedBy = [ "multi-user.target" ];
    script = ''
      src="$(sed -n 's/^Image=file:\/\///p' /home/Yuhw/.config/plasma-org.kde.plasma.desktop-appletsrc | head -n1)"
      if [ -z "$src" ] || [ ! -r "$src" ]; then
        src="$(sed -n 's/^Image=//p' /home/Yuhw/.config/kscreenlockerrc | head -n1)"
      fi
      if [ -n "$src" ] && [ -r "$src" ]; then
        install -Dm644 -o sddm -g sddm "$src" /var/lib/sddm/wallpaper.png
      fi
    '';
    serviceConfig.Type = "oneshot";
  };

  systemd.paths.sddm-wallpaper = {
    wantedBy = [ "multi-user.target" ];
    pathConfig.PathChanged = "/home/Yuhw/.config/plasma-org.kde.plasma.desktop-appletsrc";
  };

  # Integração com celular (firewall e uinput configurados pela opção).
  programs.kdeconnect.enable = true;

  systemd.user.services.kde-gtk-colors-reassert = {
    description = "Reapply Wild OS Glass CSS after KDE overwrites GTK colors.css";
    wantedBy = [ "graphical-session.target" ];
    partOf = [ "graphical-session.target" ];
    after = [ "graphical-session.target" ];
    serviceConfig = {
      ExecStart = "${gtkColorsReassert}/bin/kde-gtk-colors-reassert";
      # No Sway/Umbriel o script sai com 0; não deve ficar reiniciando.
      Restart = "on-failure";
      RestartSec = 2;
    };
  };

  # Tema GTK3/4 "Wild OS Glass": base adw-gtk3 + camada translúcida azulada
  # no estilo da janela de loading do Wild OS. O kde-material-you-colors
  # recolore tudo conforme o papel de parede; o hook abaixo injeta a paleta
  # Material You e o CSS do vidro no colors.css (que o GTK3 recarrega ao
  # vivo quando o wallpaper muda).
  environment.sessionVariables = {
    GTK_THEME = "wildos-glass-dark";
    # Ordem das GPUs para o KWin: a primeira vira a GPU primária do
    # compositor. O KWin usa ':' como separador, então não dá para usar os
    # symlinks by-path (que têm ':' no nome). Criamos symlinks estáveis sem
    # ':' via udev (rx7600/rx5500); no boot windows-vfio só o da RX 7600
    # existe e o caminho ausente da RX 5500 XT é ignorado pelo KWin.
    KWIN_DRM_DEVICES = "/dev/dri/rx7600:/dev/dri/rx5500";
  };

  # Symlinks estáveis para as GPUs (o KWIN_DRM_DEVICES não aceita ':' nos
  # caminhos, então não dá para usar /dev/dri/by-path). Casam pelo ID PCI:
  # RX 7600 (1002:7480, slot 0a:00.0) e RX 5500 XT (1002:7340, slot 07:00.0).
  # No boot windows-vfio a RX 5500 XT está presa ao vfio-pci e só o symlink
  # da RX 7600 é criado.
  services.udev.extraRules = ''
    SUBSYSTEM=="drm", KERNEL=="card*", ATTRS{vendor}=="0x1002", ATTRS{device}=="0x7480", SYMLINK+="dri/rx7600"
    SUBSYSTEM=="drm", KERNEL=="card*", ATTRS{vendor}=="0x1002", ATTRS{device}=="0x7340", SYMLINK+="dri/rx5500"
  '';

  environment.systemPackages = [
    # Menus de contexto do Dolphin para manipular imagens (redimensionar,
    # converter, metadados, wallpaper...).
    (pkgs.callPackage ../../pkgs/kde/kde-service-menu-reimage.nix { })
    # Menu "Convert to" no Dolphin: documentos (PDF/Office), vídeo e áudio;
    # imagens ficam por conta do Reimage para não duplicar opções.
    (pkgs.callPackage ../../pkgs/kde/dolphin-convert-to.nix { })

    kdeMaterialYouGtk

    # Aparência e apps do desktop (Material You, GTK/Qt e utilitários KDE)
    pkgs.kde-material-you-colors
    pkgs.plasma-panel-colorizer
    pkgs.adw-gtk3
    wildosGlass
    wildosDecoration
    pkgs.qt6Packages.qtstyleplugin-kvantum
    pkgs.kdePackages.filelight
    pkgs.haruna

    # Extras do KDE
    pkgs.kdePackages.kio-admin # "abrir como administrador" no Dolphin
    pkgs.kdePackages.dolphin-plugins # git, ISO, etc. no menu do Dolphin
    pkgs.kdePackages.ffmpegthumbs # miniaturas de vídeo
    pkgs.kdePackages.kdegraphics-thumbnailers # miniaturas de PDF/PS/etc.
    pkgs.kdePackages.kcalc
    pkgs.kdePackages.kfind
    pkgs.kdePackages.partitionmanager
    pkgs.kdePackages.kolourpaint

    # Extração de RAR no Ark (o RAR é proprietário, o Ark usa esse binário)
    pkgs.unrar

    # Trabalho: office, impressão e digitalização
    pkgs.libreoffice-qt
    pkgs.kdePackages.print-manager
    pkgs.system-config-printer
    pkgs.kdePackages.skanlite

    # Certificado digital (A1/A3) nos navegadores
    pkgs.nss.tools # certutil (Firefox/Chrome usam banco NSS)
    pkgs.opensc # módulo PKCS#11 para token A3
    pkgs.pcsc-tools # pcsc_scan para diagnosticar leitor
    pkgs.p11-kit
  ];

  # Ensure Flathub is configured on first boot
  systemd.services.flatpak-flathub = {
    description = "Ensure Flathub remote is configured";
    wantedBy = [ "multi-user.target" ];
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    serviceConfig.Type = "oneshot";
    script = ''
      ${pkgs.flatpak}/bin/flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
    '';
  };
}
