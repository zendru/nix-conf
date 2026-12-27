{ pkgs, ... }:

let
  # Tema do SDDM (Breeze) com o mesmo papel de parede do desktop.
  sddmTheme = pkgs.callPackage ../pkgs/kde/sddm-breeze-material-you.nix { };
  # Tema GTK "Wild OS Glass" (base adw-gtk3 + camada de vidro azulada que
  # segue a paleta Material You do wallpaper).
  wildosGlass = pkgs.callPackage ../pkgs/gtk/wildos-glass.nix { };
  # Decoração de janela do KWin no mesmo estilo (título escuro, botões
  # redondos com chevron/X).
  wildosDecoration = pkgs.callPackage ../pkgs/kde/wildos-window-decoration.nix { };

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
    ];
    text = ''
      set -euo pipefail

      mkdir -p "$HOME/.config/gtk-3.0" "$HOME/.config/gtk-4.0"
      /run/current-system/sw/bin/kde-material-you-gtk >/dev/null 2>&1 || true

      inotifywait -m -q -e close_write -e moved_to -e create --format '%w%f' \
        "$HOME/.config/gtk-3.0" "$HOME/.config/gtk-4.0" |
      while IFS= read -r path; do
        case "$path" in
          */colors.css)
            if ! grep -q 'kde-material-you-gtk:start' "$path" 2>/dev/null; then
              /run/current-system/sw/bin/kde-material-you-gtk >/dev/null 2>&1 || true
            fi
            ;;
          */gtk.css)
            if ! grep -q 'wildos-glass.css' "$path" 2>/dev/null; then
              /run/current-system/sw/bin/kde-material-you-gtk >/dev/null 2>&1 || true
            fi
            ;;
        esac
      done
    '';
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
      Restart = "always";
      RestartSec = 2;
    };
  };

  # Tema GTK3/4 "Wild OS Glass": base adw-gtk3 + camada translúcida azulada
  # no estilo da janela de loading do Wild OS. O kde-material-you-colors
  # recolore tudo conforme o papel de parede; o hook abaixo injeta a paleta
  # Material You e o CSS do vidro no colors.css (que o GTK3 recarrega ao
  # vivo quando o wallpaper muda).
  environment.sessionVariables.GTK_THEME = "wildos-glass-dark";

  environment.systemPackages = [
    # Menus de contexto do Dolphin para manipular imagens (redimensionar,
    # converter, metadados, wallpaper...).
    (pkgs.callPackage ../pkgs/kde/kde-service-menu-reimage.nix { })
    # Menu "Convert to" no Dolphin: documentos (PDF/Office), vídeo e áudio;
    # imagens ficam por conta do Reimage para não duplicar opções.
    (pkgs.callPackage ../pkgs/kde/dolphin-convert-to.nix { })

    (pkgs.writeShellApplication {
      name = "kde-material-you-gtk";
      runtimeInputs = with pkgs; [
        jq
        gawk
        coreutils
        procps
      ];
      text = ''
        set -euo pipefail

        user="''${USER:-$(id -un)}"
        json="''${TMPDIR:-/tmp}/kde-material-you-colors-''${user}.json"

        if [ ! -r "$json" ]; then
          echo "kde-material-you-gtk: palette JSON not found: $json" >&2
          exit 0
        fi

        IFS=$'\t' read -r primary on_primary accent surface surface_container_low \
          surface_container surface_container_high surface_container_highest \
          on_surface on_surface_variant outline outline_variant error on_error < <(
          jq -r '[
            .schemes.dark.primary,
            .schemes.dark.onPrimary,
            (.schemes.dark.primaryFixed // .schemes.dark.primary),
            .schemes.dark.surface,
            .schemes.dark.surfaceContainerLow,
            .schemes.dark.surfaceContainer,
            .schemes.dark.surfaceContainerHigh,
            .schemes.dark.surfaceContainerHighest,
            .schemes.dark.onSurface,
            .schemes.dark.onSurfaceVariant,
            .schemes.dark.outline,
            .schemes.dark.outlineVariant,
            .schemes.dark.error,
            .schemes.dark.onError
          ] | @tsv' "$json"
        )

        # Cores extras para a paleta ANSI do kitty.
        IFS=$'\t' read -r secondary tertiary primary_fixed tertiary_container \
          secondary_fixed on_primary_container on_secondary_container \
          on_tertiary_container on_error_container < <(
          jq -r '[
            .schemes.dark.secondary,
            .schemes.dark.tertiary,
            .schemes.dark.primaryFixed,
            .schemes.dark.tertiaryContainer,
            .schemes.dark.secondaryFixed,
            .schemes.dark.onPrimaryContainer,
            .schemes.dark.onSecondaryContainer,
            .schemes.dark.onTertiaryContainer,
            .schemes.dark.onErrorContainer
          ] | @tsv' "$json"
        )

        if [ -z "''${primary:-}" ] || [ -z "''${on_primary:-}" ] ||
          [ -z "''${surface:-}" ] || [ -z "''${surface_container:-}" ] ||
          [ -z "''${on_surface:-}" ]; then
          echo "kde-material-you-gtk: could not read palette colors from $json" >&2
          exit 0
        fi

        accent="''${accent:-$primary}"

        gtk3="$HOME/.config/gtk-3.0"
        gtk4="$HOME/.config/gtk-4.0"
        mkdir -p "$gtk3" "$gtk4"
        rm -f "$gtk3/wildos-glass.css" "$gtk4/wildos-glass.css"
        cp ${wildosGlass}/share/wildos-glass/gtk3.css "$gtk3/wildos-glass.css"
        cp ${wildosGlass}/share/wildos-glass/gtk4.css "$gtk4/wildos-glass.css"
        chmod 644 "$gtk3/wildos-glass.css" "$gtk4/wildos-glass.css"

        # O tema GTK é escuro: usa a variante breeze-dark dos ícones (a
        # "breeze" normal tem ícones escuros feitos para fundo claro, que
        # somem no vidro escuro do Geany/Remmina etc.).
        for dir in "$gtk3" "$gtk4"; do
          settings="$dir/settings.ini"
          if [ -f "$settings" ]; then
            if grep -q '^gtk-icon-theme-name=' "$settings"; then
              sed -i 's/^gtk-icon-theme-name=.*/gtk-icon-theme-name=breeze-dark/' "$settings"
            else
              printf '\ngtk-icon-theme-name=breeze-dark\n' >> "$settings"
            fi
          fi
        done

        old_mtime3="$(stat -c %y "$gtk3/colors.css" 2>/dev/null || true)"
        old_mtime4="$(stat -c %y "$gtk4/colors.css" 2>/dev/null || true)"

        defs="@define-color accent_bg_color $primary;
        @define-color accent_fg_color $on_primary;
        @define-color accent_color $accent;
        @define-color destructive_bg_color $error;
        @define-color destructive_fg_color $on_error;
        @define-color destructive_color $error;
        @define-color error_bg_color $error;
        @define-color error_fg_color $on_error;
        @define-color error_color $error;
        @define-color window_bg_color $surface_container;
        @define-color window_fg_color $on_surface;
        @define-color view_bg_color $surface;
        @define-color view_fg_color $on_surface;
        @define-color headerbar_bg_color $surface_container_high;
        @define-color headerbar_fg_color $on_surface;
        @define-color headerbar_border_color $outline_variant;
        @define-color headerbar_backdrop_color $surface_container;
        @define-color sidebar_bg_color $surface_container_high;
        @define-color sidebar_fg_color $on_surface;
        @define-color sidebar_backdrop_color $surface_container;
        @define-color secondary_sidebar_bg_color $surface_container;
        @define-color secondary_sidebar_fg_color $on_surface;
        @define-color secondary_sidebar_backdrop_color $surface_container_low;
        @define-color card_bg_color $surface_container_high;
        @define-color card_fg_color $on_surface;
        @define-color dialog_bg_color $surface_container_highest;
        @define-color dialog_fg_color $on_surface;
        @define-color popover_bg_color $surface_container_highest;
        @define-color popover_fg_color $on_surface;
        @define-color thumbnail_bg_color $surface_container_highest;
        @define-color thumbnail_fg_color $on_surface;
        @define-color theme_bg_color $surface_container;
        @define-color theme_fg_color $on_surface;
        @define-color theme_base_color $surface;
        @define-color theme_text_color $on_surface;
        @define-color theme_selected_bg_color $primary;
        @define-color theme_selected_fg_color $on_primary;
        @define-color theme_unfocused_bg_color $surface_container;
        @define-color theme_unfocused_fg_color $on_surface_variant;
        @define-color theme_unfocused_base_color $surface;
        @define-color theme_unfocused_text_color $on_surface;
        @define-color theme_unfocused_selected_bg_color $primary;
        @define-color theme_unfocused_selected_fg_color $on_primary;
        @define-color insensitive_bg_color $surface_container_low;
        @define-color insensitive_fg_color $outline;
        @define-color insensitive_base_color $surface;
        @define-color unfocused_insensitive_color $outline;
        @define-color borders $outline_variant;
        @define-color unfocused_borders $outline_variant;"

        root4=":root {
          --accent-blue: $primary;
          --accent-bg-color: $primary;
          --accent-fg-color: $on_primary;
          --accent-color: $accent;
          --window-bg-color: $surface_container;
          --window-fg-color: $on_surface;
          --view-bg-color: $surface;
          --view-fg-color: $on_surface;
          --headerbar-bg-color: $surface_container_high;
          --headerbar-fg-color: $on_surface;
          --sidebar-bg-color: $surface_container_high;
          --sidebar-fg-color: $on_surface;
          --secondary-sidebar-bg-color: $surface_container;
          --secondary-sidebar-fg-color: $on_surface;
          --card-bg-color: $surface_container_high;
          --card-fg-color: $on_surface;
          --dialog-bg-color: $surface_container_highest;
          --dialog-fg-color: $on_surface;
          --popover-bg-color: $surface_container_highest;
          --popover-fg-color: $on_surface;
        }"

        printf '/* Generated by kde-material-you-gtk. Do not edit. */\n%s\n' \
          "$defs" > "$gtk3/material-you.css"
        printf '/* Generated by kde-material-you-gtk. Do not edit. */\n%s\n%s\n' \
          "$defs" "$root4" > "$gtk4/material-you.css"

        for dir in "$gtk3" "$gtk4"; do
          cat > "$dir/gtk.css" <<'EOF'
        @import 'colors.css';
        @import 'material-you.css';
        @import 'wildos-glass.css';
        EOF
        done

        # O plugin gtkconfig do KDE reescreve colors.css logo depois de trocar
        # o esquema de cores, e o colorreload-gtk-module do GTK3 só recarrega
        # colors.css ao vivo. Espera a reescrita e anexa a paleta atual ali
        # tambem, para apps GTK3 ja abertos atualizarem sem reiniciar.
        gtk3_changed=false
        for _ in {1..20}; do
          new_mtime3="$(stat -c %y "$gtk3/colors.css" 2>/dev/null || true)"
          if [ -n "$new_mtime3" ] && [ "$new_mtime3" != "$old_mtime3" ]; then
            gtk3_changed=true
            break
          fi
          sleep 0.05
        done

        glass3_css="$(cat ${wildosGlass}/share/wildos-glass/gtk3.css)"
        glass4_css="$(cat ${wildosGlass}/share/wildos-glass/gtk4.css)"

        block3="/* kde-material-you-gtk:start */
        $defs
        $glass3_css"

        block4="/* kde-material-you-gtk:start */
        $defs
        $root4
        $glass4_css"

        apply_colors_css() {
          local file="$1"
          local body="$2"
          local tmp
          tmp="''${file}.kmy.$$"
          if [ -f "$file" ]; then
            awk '/^\/\* kde-material-you-gtk:start \*\/$/{exit} {print}' "$file" > "$tmp"
          else
            : > "$tmp"
          fi
          if [ -s "$tmp" ] && [ -n "$(tail -c 1 "$tmp")" ]; then
            printf '\n' >> "$tmp"
          fi
          printf '%s\n' "$body" >> "$tmp"
          mv -f "$tmp" "$file"
        }

        apply_colors_css "$gtk3/colors.css" "$block3"

        if [ "$gtk3_changed" = true ]; then
          for _ in {1..10}; do
            new_mtime4="$(stat -c %y "$gtk4/colors.css" 2>/dev/null || true)"
            if [ -n "$new_mtime4" ] && [ "$new_mtime4" != "$old_mtime4" ]; then
              break
            fi
            sleep 0.05
          done
        fi
        apply_colors_css "$gtk4/colors.css" "$block4"

        # Tema do kitty seguindo a mesma paleta (sempre o esquema dark,
        # igual ao GTK).
        kitty="$HOME/.config/kitty"
        mkdir -p "$kitty"
        cat > "$kitty/material-you.conf" <<EOF
        # Generated by kde-material-you-gtk. Do not edit.
        foreground ''${on_surface}
        background ''${surface}
        cursor ''${primary}
        cursor_text_color ''${on_primary}
        selection_background ''${primary}
        selection_foreground ''${on_primary}
        url_color ''${accent}
        active_border_color ''${primary}
        inactive_border_color ''${outline_variant}
        active_tab_background ''${primary}
        active_tab_foreground ''${on_primary}
        inactive_tab_background ''${surface_container}
        inactive_tab_foreground ''${on_surface_variant}
        tab_bar_background ''${surface_container_low}
        mark1_foreground ''${error}
        mark1_background ''${surface_container_highest}
        mark2_foreground ''${primary}
        mark2_background ''${surface_container_highest}
        mark3_foreground ''${accent}
        mark3_background ''${surface_container_highest}
        # ANSI: o "verde" (color2) segue o accent do sistema.
        color0 ''${surface_container_highest}
        color1 ''${error}
        color2 ''${primary}
        color3 ''${tertiary}
        color4 ''${secondary}
        color5 ''${primary_fixed}
        color6 ''${on_primary_container}
        color7 ''${on_surface_variant}
        color8 ''${outline}
        color9 ''${on_error_container}
        color10 ''${primary_fixed}
        color11 ''${tertiary_container}
        color12 ''${secondary_fixed}
        color13 ''${on_tertiary_container}
        color14 ''${on_secondary_container}
        color15 ''${on_surface}
        EOF

        sed -i 's/^[[:space:]]*//' "$kitty/material-you.conf"

        # Recarrega a config dos kitty abertos (SIGUSR1).
        pkill -USR1 -x kitty 2>/dev/null || true
      '';
    })

    # Aparência e apps do desktop (Material You, GTK/Qt e utilitários KDE)
    pkgs.kde-material-you-colors
    pkgs.plasma-panel-colorizer
    pkgs.tokyonight-gtk-theme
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
