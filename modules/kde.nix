{ pkgs, ... }:

{
  # KDE Plasma 6 (Wayland)
  services = {
    displayManager = {
      sddm = {
        enable = true;
        wayland.enable = true;
      };
      autoLogin = {
        enable = true;
        user = "Yuhw";
      };
    };
    desktopManager.plasma6.enable = true;
    flatpak.enable = true;
  };

  # Integração com celular (firewall e uinput configurados pela opção).
  programs.kdeconnect.enable = true;

  # Tema GTK3/4 no visual do libadwaita (dark). O kde-material-you-colors
  # recolore o Plasma conforme o papel de parede; o hook abaixo sincroniza
  # o accent do adw-gtk3-dark com a paleta Material You gerada por ele.
  environment.sessionVariables.GTK_THEME = "adw-gtk3-dark";

  environment.systemPackages = [
    # Menus de contexto do Dolphin para manipular imagens (redimensionar,
    # converter, metadados, wallpaper...).
    (pkgs.callPackage ../pkgs/kde-service-menu-reimage.nix { })

    (pkgs.writeShellApplication {
      name = "kde-material-you-gtk";
      runtimeInputs = with pkgs; [
        jq
        gawk
        coreutils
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

        block3="/* kde-material-you-gtk:start */
        $defs"

        block4="$block3
        $root4"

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
      '';
    })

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
