{ lib, pkgs, ... }:

let
  umbrielDir = ../../pkgs/umbriel;
  umbrielTemplates = umbrielDir + "/templates";

  # Paleta padrão (antes do pywal gerar as cores do wallpaper) — combina
  # com o tema Wild OS Glass/Material You escuro.
  colorDefaults = {
    "@BG@" = "#12141a";
    "@BG_TRANS@" = "rgba(18, 20, 26, 0.88)";
    "@BG_ALT@" = "#1d2029";
    "@BG_ALT_TRANS@" = "rgba(29, 32, 41, 0.96)";
    "@BG_HOVER@" = "#272b36";
    "@MODULE_BG@" = "rgba(42, 45, 54, 0.72)";
    "@FG@" = "#e6e1e5";
    "@FG_MUTED@" = "rgba(230, 225, 229, 0.72)";
    "@FG_DIM@" = "#9aa0a6";
    "@ACCENT@" = "#8ab4f8";
    "@ACCENT_FG@" = "#101219";
    "@ACCENT_TRANS@" = "rgba(138, 180, 248, 0.18)";
    "@ACCENT_SOFT@" = "rgba(138, 180, 248, 0.16)";
    "@ACCENT_BORDER@" = "rgba(138, 180, 248, 0.35)";
    "@ACCENT_BORDER_SOFT@" = "rgba(138, 180, 248, 0.16)";
    "@URGENT@" = "#f28b82";
    "@URGENT_TRANS@" = "rgba(242, 139, 130, 0.22)";
    "@GREEN@" = "#81c995";
    "@GREEN_TRANS@" = "rgba(129, 201, 149, 0.18)";
    "@YELLOW@" = "#ffd6a5";
    "@MEM@" = "#b7c9ff";
    "@PURPLE@" = "#d0bcff";
    "@CYAN@" = "#c4e7ff";
    "@WHITE@" = "#e6e1e5";
    "@MUTED@" = "#8b8f9a";
    "@BORDER@" = "#343946";
    "@CARD_BG@" = "rgba(230, 225, 229, 0.07)";
    "@CARD_HOVER@" = "rgba(230, 225, 229, 0.12)";
  };

  renderTemplate =
    file:
    builtins.replaceStrings (builtins.attrNames colorDefaults) (builtins.attrValues colorDefaults) (
      builtins.readFile file
    );

  mkTool =
    name: runtimeInputs:
    pkgs.writeShellApplication {
      inherit name runtimeInputs;
      text = builtins.readFile (umbrielDir + "/scripts/${name}.sh");
    };

  # O JamesDSP registra o ícone SNI como "jamesdsp-tray", mas o pacote só
  # instala "jamesdsp"; criamos o alias para a bandeja da Waybar exibir.
  jamesdspTrayIcon = pkgs.runCommand "jamesdsp-tray-icon" { } ''
    mkdir -p $out/share/icons/hicolor/512x512/apps $out/share/icons/hicolor/scalable/apps
    ln -s ${pkgs.jamesdsp}/share/icons/hicolor/512x512/apps/jamesdsp.png \
      $out/share/icons/hicolor/512x512/apps/jamesdsp-tray.png
    ln -s ${pkgs.jamesdsp}/share/icons/hicolor/scalable/apps/jamesdsp.svg \
      $out/share/icons/hicolor/scalable/apps/jamesdsp-tray.svg
  '';

  wildosRofi = mkTool "wildos-rofi" [ pkgs.rofi ];

  wildosSwaync = mkTool "wildos-swaync" [ pkgs.procps pkgs.swaynotificationcenter ];

  wildosGpus = mkTool "wildos-gpus" [
    pkgs.coreutils
    pkgs.gawk
    pkgs.jq
  ];

  wildosMedia = mkTool "wildos-media" [
    pkgs.coreutils
    pkgs.jq
    pkgs.playerctl
  ];

  wildosCputemp = mkTool "wildos-cputemp" [
    pkgs.coreutils
    pkgs.jq
  ];

  wildosCpu = mkTool "wildos-cpu" [
    pkgs.coreutils
    pkgs.gnugrep
    pkgs.gnused
    pkgs.jq
  ];

  wildosPerf = mkTool "wildos-perf" [
    pkgs.coreutils
    pkgs.jq
    pkgs.libnotify
    pkgs.power-profiles-daemon
    pkgs.procps
    wildosRofi
  ];

  wildosIconPicker = mkTool "wildos-icon-picker" [
    pkgs.coreutils
    pkgs.glib
    pkgs.gnugrep
    pkgs.gnused
    pkgs.kdePackages.kconfig
    pkgs.libnotify
    wildosRofi
  ];

  wildosPowerMenu = mkTool "wildos-power-menu" [
    pkgs.coreutils
    wildosRofi
    pkgs.swaylock
    pkgs.systemd
    pkgs.umbriel
  ];

  wildosClipboard = mkTool "wildos-clipboard" [
    pkgs.cliphist
    pkgs.coreutils
    wildosRofi
    pkgs.wl-clipboard
  ];

  wildosWallpaper = mkTool "wildos-wallpaper" [
    pkgs.coreutils
    pkgs.gnused
    pkgs.procps
    pkgs.swaybg
  ];

  wildosScreenshot = mkTool "wildos-screenshot" [
    pkgs.coreutils
    pkgs.grim
    pkgs.libnotify
    pkgs.slurp
    pkgs.wl-clipboard
  ];

  wildosWaybar = mkTool "wildos-waybar" [
    pkgs.coreutils
    pkgs.procps
    pkgs.systemd
    pkgs.waybar
    wildosSwaync
  ];

  wildosTheme = mkTool "wildos-theme" [
    pkgs.coreutils
    pkgs.gnugrep
    pkgs.gnused
    pkgs.jq
    pkgs.kdePackages.kconfig
    pkgs.procps
    pkgs.pywal
    pkgs.swaynotificationcenter
    pkgs.systemd
    wildosWaybar
  ];

  wildosWallpaperPick = mkTool "wildos-wallpaper-pick" [
    pkgs.bash
    pkgs.coreutils
    pkgs.findutils
    pkgs.imagemagick
    pkgs.libnotify
    pkgs.procps
    wildosRofi
    wildosTheme
    wildosWallpaper
  ];

  wildosIdle = mkTool "wildos-idle" [
    pkgs.swayidle
    pkgs.swaylock
    pkgs.umbriel
  ];

  wildosPerfDesktop = pkgs.makeDesktopItem {
    name = "wildos-perf";
    desktopName = "wildos-perf.desktop";
    exec = "wildos-perf menu";
    icon = "utilities-system-monitor";
    comment = "Escolher o perfil de desempenho do sistema";
    categories = [ "Settings" "System" ];
    terminal = false;
    type = "Application";
  };

  wildosIconPickerDesktop = pkgs.makeDesktopItem {
    name = "wildos-icon-picker";
    desktopName = "wildos-icon-picker.desktop";
    exec = "wildos-icon-picker";
    icon = "preferences-desktop-icons";
    comment = "Trocar o tema de ícones GTK/Qt do sistema";
    categories = [ "Settings" "DesktopSettings" ];
    terminal = false;
    type = "Application";
  };

  wildosWallpaperDesktop = pkgs.makeDesktopItem {
    name = "wildos-wallpaper-pick";
    desktopName = "wildos-wallpaper-pick.desktop";
    exec = "wildos-wallpaper-pick";
    icon = "preferences-desktop-wallpaper";
    comment = "Trocar o papel de parede e gerar as cores do tema com pywal";
    categories = [ "Settings" "DesktopSettings" ];
    terminal = false;
    type = "Application";
  };
in
{
  # Umbriel como sessão extra no SDDM; Plasma continua sendo o padrão.
  programs.umbriel.enable = true;

  # O portal padrão do Umbriel não implementa Secret; sem isso o Chrome/
  # Electron (os_crypt via portal Secret) e apps via libsecret não achariam
  # o KWallet. O KWallet já é desbloqueado pelo PAM do SDDM no login.
  xdg.portal.config.umbriel = {
    default = [
      "umbriel"
      "gtk"
    ];
    "org.freedesktop.impl.portal.FileChooser" = [
      "luciole"
      "gtk"
    ];
    "org.freedesktop.impl.portal.Secret" = [ "kwallet" ];
  };

  # Garante que o compositor use a RX 7600 como GPU primária (mesma ordem
  # dos symlinks do KWin/Sway) e o cursor do tema escuro.
  systemd.user.services.umbriel.environment = {
    WLR_DRM_DEVICES = "/dev/dri/rx7600:/dev/dri/rx5500";
    XCURSOR_THEME = "breeze_cursors";
    XCURSOR_SIZE = "24";
    QT_QPA_PLATFORMTHEME = "kde";
  };

  security.pam.services.swaylock = { };

  # Habilita caminhos de plugins Qt no perfil (necessário para qt5ct/qt6ct);
  # o platform theme em si só é ativado na sessão Umbriel, sem afetar o Plasma.
  qt.enable = true;

  environment.etc = {
    "xdg/umbriel/config.toml".source = umbrielDir + "/config.toml";
    "xdg/waybar/config".source = umbrielDir + "/waybar-config.json";
    "xdg/waybar/style.css".text = renderTemplate (umbrielTemplates + "/waybar-style.css");
    "xdg/rofi/config.rasi".source = umbrielDir + "/rofi-config.rasi";
    "xdg/rofi/wildos.rasi".text = renderTemplate (umbrielTemplates + "/rofi-wildos.rasi");
    "xdg/wildos/swaync-config.json".source = umbrielDir + "/swaync-config.json";
    "xdg/wildos/swaync.css".text = renderTemplate (umbrielTemplates + "/swaync.css");
    "xdg/autostart/nm-applet.desktop".text = ''
      [Desktop Entry]
      Type=Application
      Name=NetworkManager Applet
      Hidden=true
    '';

    # Templates usados pelo wildos-theme para gerar as cores do wallpaper.
    "xdg/wildos/waybar-style.css.in".source = umbrielTemplates + "/waybar-style.css";
    "xdg/wildos/rofi-wildos.rasi.in".source = umbrielTemplates + "/rofi-wildos.rasi";
    "xdg/wildos/swaync.css.in".source = umbrielTemplates + "/swaync.css";
  };

  environment.systemPackages = with pkgs; [
    # Barra, menus, notificações e utilidades da sessão
    waybar
    rofi
    swaynotificationcenter
    swaybg
    swayidle
    swaylock
    brightnessctl
    playerctl
    pavucontrol
    nwg-look
    wl-clipboard
    cliphist
    grim
    slurp
    swappy
    networkmanagerapplet
    pywal
    libsForQt5.qt5ct
    qt6Packages.qt6ct

    # Fontes e pacotes de ícones para o seletor
    nerd-fonts.jetbrains-mono
    papirus-icon-theme
    colloid-icon-theme
    qogir-icon-theme
    jamesdspTrayIcon

    # Scripts próprios (nomes históricos "wildos-*", agora usados no Umbriel)
    wildosRofi
    wildosSwaync
    wildosGpus
    wildosMedia
    wildosCpu
    wildosCputemp
    wildosPerf
    wildosIconPicker
    wildosPowerMenu
    wildosClipboard
    wildosScreenshot
    wildosWallpaper
    wildosWallpaperPick
    wildosWaybar
    wildosTheme
    wildosIdle
    wildosPerfDesktop
    wildosIconPickerDesktop
    wildosWallpaperDesktop
  ];
}
