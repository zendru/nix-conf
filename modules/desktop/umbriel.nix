{
  config,
  lib,
  pkgs,
  ...
}:

let
  umbrielDir = ../../pkgs/umbriel;
  umbrielTemplates = umbrielDir + "/templates";

  # No Umbriel 1.1.0, scheduledFullscreen() exclui explicitamente o modo
  # Mod+Alt+F. Estenda apenas a opacidade, sem alterar o layout desse modo.
  wildosUmbriel = pkgs.umbriel.overrideAttrs (old: {
    postPatch = (old.postPatch or "") + ''
      substituteInPlace src/view/view_animation.cpp \
        --replace-fail 'scheduledFullscreen() && config().appearance.opaqueFullscreen' \
          '(scheduledFullscreen() || windowedFullscreen()) && config().appearance.opaqueFullscreen'
      substituteInPlace src/view/view_state.cpp \
        --replace-fail 'm_windowedFullscreen = windowed;' \
          'm_windowedFullscreen = windowed;
          applyEffectiveOpacity();'
    '';
  });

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
    "@DOLPHIN_ICON@" = "${config.users.users.Yuhw.home}/.config/wildos/dolphin.svg";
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

  rofiWithCalc = pkgs.rofi.override { plugins = [ pkgs.rofi-calc ]; };
  rofiGames = pkgs.writeScript "rofi-jogos" ''
    #!${(pkgs.python3.withPackages (p: [ p.pygobject3 ]))}/bin/python3
    import os
    import sys
    from gi.repository import Gio

    if os.environ.get("ROFI_RETV", "0") == "0":
        print("\0no-custom\x1ftrue")
        for app in Gio.AppInfo.get_all():
            if not isinstance(app, Gio.DesktopAppInfo) or not app.should_show():
                continue
            if "Game" not in (app.get_categories() or "").split(";"):
                continue
            icon = app.get_string("Icon") or ""
            print(f"{app.get_display_name()}\0info\x1f{app.get_id()}\x1ficon\x1f{icon}")
    elif os.environ.get("ROFI_RETV") == "1":
        app = Gio.DesktopAppInfo.new(os.environ["ROFI_INFO"])
        if app:
            os.dup2(sys.stderr.fileno(), sys.stdout.fileno())
            app.launch([], None)
  '';
  tesseractPt = pkgs.tesseract.override {
    enableLanguages = [
      "eng"
      "por"
    ];
  };

  wildosRofi = mkTool "wildos-rofi" [ rofiWithCalc ];

  wildosSwaync = mkTool "wildos-swaync" [
    pkgs.systemd
    pkgs.swaynotificationcenter
  ];

  panelPython = pkgs.python3.withPackages (p: [
    p.pygobject3
    p.pycairo
    p.psutil
  ]);
  wildosPanel = pkgs.stdenvNoCC.mkDerivation {
    name = "wildos-panel";
    src = umbrielDir + "/panel";
    nativeBuildInputs = [
      pkgs.wrapGAppsHook3
      pkgs.gobject-introspection
    ];
    buildInputs = [
      pkgs.gtk3
      pkgs.gtk-layer-shell
      pkgs.networkmanager
    ];
    installPhase = ''
      mkdir -p "$out/bin" "$out/share/wildos"
      cp *.py *.css "$out/share/wildos/"
      cat > "$out/bin/wildos-panel" <<EOF
      #!${pkgs.runtimeShell}
      exec ${panelPython}/bin/python3 "$out/share/wildos/main.py" "\$@"
      EOF
      chmod +x "$out/bin/wildos-panel"
    '';
  };

  wildosMedia = mkTool "wildos-media" [
    pkgs.coreutils
    pkgs.jq
    pkgs.playerctl
  ];

  wildosOpencode = mkTool "wildos-opencode" [
    pkgs.coreutils
    pkgs.jq
    pkgs.opencode
  ];

  wildosOsd = mkTool "wildos-osd" [
    pkgs.brightnessctl
    pkgs.coreutils
    pkgs.gawk
    pkgs.libnotify
    pkgs.wireplumber
  ];

  wildosPerf = mkTool "wildos-perf" [
    pkgs.coreutils
    pkgs.jq
    pkgs.libnotify
    pkgs.power-profiles-daemon
    pkgs.procps
    wildosRofi
  ];

  wildosIconPicker = pkgs.writeShellApplication {
    name = "wildos-icon-picker";
    runtimeInputs = with pkgs; [
      coreutils
      dbus
      glib
      gnugrep
      gnused
      kdePackages.kconfig
      libnotify
      wildosIcons
      wildosRofi
    ];
    runtimeEnv.GSETTINGS_SCHEMA_DIR = "${pkgs.gsettings-desktop-schemas}/share/gsettings-schemas/${pkgs.gsettings-desktop-schemas.name}/glib-2.0/schemas";
    text = builtins.readFile (umbrielDir + "/scripts/wildos-icon-picker.sh");
  };

  wildosPowerMenu = mkTool "wildos-power-menu" [
    pkgs.coreutils
    wildosRofi
    wildosLock
    pkgs.systemd
    wildosUmbriel
  ];

  wildosClipboard = mkTool "wildos-clipboard" [
    pkgs.cliphist
    pkgs.coreutils
    wildosRofi
    pkgs.wl-clipboard
  ];

  wildosClipboardStatus = mkTool "wildos-clipboard-status" [
    pkgs.coreutils
    pkgs.jq
    pkgs.wl-clipboard
  ];

  wildosDetach = mkTool "wildos-detach" [
    pkgs.coreutils
    pkgs.systemd
  ];

  wildosBluetooth = mkTool "wildos-bluetooth" [
    pkgs.bluez
    pkgs.coreutils
    pkgs.gnugrep
  ];

  wildosNightlight = mkTool "wildos-nightlight" [
    pkgs.coreutils
    pkgs.procps
    pkgs.systemd
    pkgs.wlsunset
  ];

  wildosRecording = mkTool "wildos-recording" [ pkgs.coreutils ];

  wildosColorpicker = mkTool "wildos-colorpicker" [
    pkgs.coreutils
    pkgs.hyprpicker
    pkgs.imagemagick
    pkgs.libnotify
  ];

  wildosOcr = mkTool "wildos-ocr" [
    pkgs.coreutils
    pkgs.gnused
    pkgs.grim
    pkgs.libnotify
    pkgs.slurp
    tesseractPt
    pkgs.wl-clipboard
  ];

  wildosCalc = mkTool "wildos-calc" [
    pkgs.coreutils
    pkgs.wl-clipboard
    wildosRofi
  ];

  wildosEmoji = mkTool "wildos-emoji" [
    pkgs.rofimoji
    rofiWithCalc
    pkgs.wl-clipboard
  ];

  wildosWallpaper = mkTool "wildos-wallpaper" [
    pkgs.awww
    pkgs.coreutils
    pkgs.gnused
    pkgs.procps
    pkgs.swaybg
    pkgs.systemd
  ];

  wildosScreenshot = mkTool "wildos-screenshot" [
    pkgs.coreutils
    pkgs.grim
    pkgs.libnotify
    pkgs.slurp
    pkgs.swappy
    pkgs.wl-clipboard
  ];

  wildosWaybar = mkTool "wildos-waybar" [
    pkgs.coreutils
    pkgs.procps
    pkgs.systemd
    pkgs.waybar
    wildosSwaync
  ];

  wildosIcons = pkgs.writeShellScriptBin "wildos-icons" ''
    exec ${pkgs.python3}/bin/python3 ${umbrielDir + "/scripts/wildos-icons.py"} "$@"
  '';

  wildosVscode = pkgs.writeShellScriptBin "wildos-vscode" ''
    exec ${pkgs.python3}/bin/python3 ${umbrielDir + "/scripts/wildos-vscode.py"} "$@"
  '';

  wildosEquibop = pkgs.writeShellScriptBin "wildos-equibop" ''
    exec ${pkgs.python3}/bin/python3 ${umbrielDir + "/scripts/wildos-equibop.py"} "$@"
  '';

  wildosTheme = mkTool "wildos-theme" [
    pkgs.bash
    pkgs.coreutils
    pkgs.diffutils
    wildosIcons
    wildosIconPicker
    wildosVscode
    wildosEquibop
    pkgs.gnugrep
    pkgs.gnused
    pkgs.jq
    pkgs.kdePackages.kconfig
    pkgs.procps
    pkgs.pywal
    pkgs.swaynotificationcenter
    pkgs.systemd
    wildosUmbriel
    wildosWaybar
  ];

  wildosWallpaperPick = mkTool "wildos-wallpaper-pick" [
    pkgs.bash
    pkgs.coreutils
    pkgs.findutils
    pkgs.imagemagick
    pkgs.libnotify
    pkgs.procps
    pkgs.util-linux
    wildosDetach
    wildosRofi
    wildosTheme
    wildosWallpaper
  ];

  wildosLock = mkTool "wildos-lock" [
    pkgs.coreutils
    pkgs.gnused
    pkgs.hyprlock
    pkgs.jq
    pkgs.procps
    pkgs.swaylock
  ];

  wildosIdle = mkTool "wildos-idle" [
    pkgs.swayidle
    wildosUmbriel
    wildosDetach
    wildosLock
  ];

  wildosPerfDesktop = pkgs.makeDesktopItem {
    name = "wildos-perf";
    desktopName = "wildos-perf.desktop";
    exec = "wildos-perf menu";
    icon = "utilities-system-monitor";
    comment = "Escolher o perfil de desempenho do sistema";
    categories = [
      "Settings"
      "System"
    ];
    terminal = false;
    type = "Application";
  };

  wildosIconPickerDesktop = pkgs.makeDesktopItem {
    name = "wildos-icon-picker";
    desktopName = "wildos-icon-picker.desktop";
    exec = "wildos-icon-picker";
    icon = "preferences-desktop-icons";
    comment = "Trocar o tema de ícones GTK/Qt do sistema";
    categories = [
      "Settings"
      "DesktopSettings"
    ];
    terminal = false;
    type = "Application";
  };

  wildosWallpaperDesktop = pkgs.makeDesktopItem {
    name = "wildos-wallpaper-pick";
    desktopName = "wildos-wallpaper-pick.desktop";
    exec = "wildos-wallpaper-pick";
    icon = "preferences-desktop-wallpaper";
    comment = "Trocar o papel de parede e gerar as cores do tema com pywal";
    categories = [
      "Settings"
      "DesktopSettings"
    ];
    terminal = false;
    type = "Application";
  };
in
{
  # Mantém as duas sessões disponíveis no SDDM.
  programs.umbriel.enable = true;
  programs.umbriel.package = wildosUmbriel;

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

  # Só existe a RX 7600: deixa o wlroots/umbrielfx detectarem a GPU sozinhos,
  # sem forçar WLR_DRM_DEVICES/WLR_RENDER_DRM_DEVICE (os caminhos by-path
  # mudam quando a topologia PCI muda).
  systemd.user.services.umbriel.environment = {
    XCURSOR_THEME = "breeze_cursors";
    XCURSOR_SIZE = "24";
    QT_QPA_PLATFORMTHEME = "kde";
  };

  # O kded é ativado via D-Bus pelo gerenciador de usuário. Limita seus
  # padrões à sessão Umbriel, preservando os arquivos do usuário e do Plasma.
  systemd.user.services.umbriel.preStart = ''
    dirs="''${XDG_CONFIG_DIRS:-/etc/xdg}"
    ${pkgs.systemd}/bin/systemctl --user set-environment \
      "XDG_CONFIG_DIRS=/etc/xdg/wildos/umbriel-kde:''${dirs#/etc/xdg/wildos/umbriel-kde:}"
  '';
  systemd.user.services.umbriel.postStop = ''
    dirs="''${XDG_CONFIG_DIRS:-/etc/xdg}"
    ${pkgs.systemd}/bin/systemctl --user set-environment \
      "XDG_CONFIG_DIRS=''${dirs#/etc/xdg/wildos/umbriel-kde:}"
  '';
  environment.etc."xdg/wildos/umbriel-kde/kded5rc".text =
    lib.concatMapStrings (module: "[Module-${module}]\nautoload=false\n")
      [
        "gtkconfig"
        "plasma_accentcolor_service"
        "lookandfeelautoswitcher"
        "plasma_session_shortcuts"
        "audioshortcutsservice"
      ];

  # Sobrescreve o swaync.service do pacote (que chama `swaync` sem argumentos e
  # carregava o config/tema padrão quando ativado via D-Bus pela Waybar).
  # Assim qualquer início (autostart do Umbriel ou ativação D-Bus) usa o
  # config/tema Wild OS definido em /etc/xdg/wildos.
  systemd.user.services.swaync = {
    description = "Swaync notification daemon (Wild OS)";
    partOf = [ "graphical-session.target" ];
    after = [ "graphical-session.target" ];
    unitConfig.ConditionEnvironment = "WAYLAND_DISPLAY";
    # Botões do painel rodam scripts wildos-* (e `systemd-run` via
    # wildos-detach) do perfil do sistema; sem isso o serviço herda só o PATH
    # mínimo do systemd user.
    path = [ "/run/current-system/sw" ];
    serviceConfig = {
      Type = "dbus";
      BusName = "org.freedesktop.Notifications";
      ExecStart = "${wildosSwaync}/bin/wildos-swaync --daemon";
      Restart = "on-failure";
    };
  };

  systemd.user.services.awww = {
    description = "awww wallpaper daemon (Wild OS)";
    partOf = [ "graphical-session.target" ];
    after = [ "graphical-session.target" ];
    unitConfig.ConditionEnvironment = "WAYLAND_DISPLAY";
    serviceConfig = {
      ExecStart = "${pkgs.awww}/bin/awww-daemon";
      Restart = "on-failure";
      RestartSec = 2;
    };
  };

  security.pam.services.swaylock = { };
  security.pam.services.hyprlock = { };

  # Habilita caminhos de plugins Qt no perfil (necessário para qt5ct/qt6ct);
  # o platform theme em si só é ativado na sessão Umbriel, sem afetar o Plasma.
  qt.enable = true;

  environment.etc = {
    "xdg/umbriel/config.toml".source = umbrielDir + "/config.toml";
    "xdg/waybar/config".source = umbrielDir + "/waybar-config.json";
    "xdg/waybar/style.css".text = renderTemplate (umbrielTemplates + "/waybar-style.css");
    "xdg/rofi/config.rasi".text = builtins.replaceStrings [ "@JOGOS@" ] [ "${rofiGames}" ] (
      builtins.readFile (umbrielDir + "/rofi-config.rasi")
    );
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
    rofiWithCalc
    rofimoji
    swaynotificationcenter
    awww
    swaybg
    swayidle
    hyprlock
    swaylock
    wlsunset
    hyprpicker
    tesseractPt
    brightnessctl
    playerctl
    pavucontrol
    nwg-look
    wl-clipboard
    wl-clip-persist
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
    adwaita-icon-theme
    qogir-icon-theme
    jamesdspTrayIcon

    # Scripts próprios (nomes históricos "wildos-*", agora usados no Umbriel)
    wildosRofi
    wildosSwaync
    wildosPanel
    wildosMedia
    wildosOpencode
    wildosOsd
    wildosPerf
    wildosIconPicker
    wildosPowerMenu
    wildosClipboard
    wildosClipboardStatus
    wildosScreenshot
    wildosDetach
    wildosBluetooth
    wildosNightlight
    wildosRecording
    wildosColorpicker
    wildosOcr
    wildosCalc
    wildosEmoji
    wildosWallpaper
    wildosWallpaperPick
    wildosWaybar
    wildosTheme
    wildosLock
    wildosIdle
    wildosPerfDesktop
    wildosIconPickerDesktop
    wildosWallpaperDesktop
  ];
}
