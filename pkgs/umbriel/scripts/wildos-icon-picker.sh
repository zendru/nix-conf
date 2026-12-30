config_dir="${XDG_CONFIG_HOME:-$HOME/.config}"
gtk3="$config_dir/gtk-3.0/settings.ini"
gtk4="$config_dir/gtk-4.0/settings.ini"
gtkrc2="$HOME/.gtkrc-2.0"
state_dir="$config_dir/wildos"
state_file="$state_dir/icon-theme"

current_icon_theme() {
  if [ -f "$gtk3" ]; then
    sed -n 's/^gtk-icon-theme-name=//p' "$gtk3" | head -n 1
  fi
}

collect_themes() {
  local dir path name
  local -A seen=()
  for dir in /run/current-system/sw/share/icons /usr/share/icons "$HOME/.local/share/icons" "$HOME/.icons"; do
    [ -d "$dir" ] || continue
    for path in "$dir"/*; do
      [ -f "$path/index.theme" ] || continue
      name="${path##*/}"
      case "$name" in
        hicolor|default|locolor) continue ;;
      esac
      [ -n "${seen[$name]:-}" ] && continue
      seen[$name]=1
      printf '%s\n' "$name"
    done
  done | sort -u
}

sync_waybar_icon() {
  local target
  target="$(wildos-icons --dolphin 2>/dev/null || true)"
  [ -n "$target" ] && [ -f "$target" ] || return 0
  if [ -f "$state_dir/waybar.css" ]; then
    sed -i -E "s|url\(\"[^\"]*dolphin[^\"]*\.svg\"\)|url(\"$target\")|g" "$state_dir/waybar.css"
  fi
}

refresh_icons() {
  # Recarrega os ícones KDE e o CSS da barra, sem recriar a bandeja. O
  # dolphin.svg da barra acompanha o tema salvo e a cor do wallpaper.
  dbus-send --session --type=signal /KIconLoader org.kde.KIconLoader.iconChanged int32:0 || true
  sync_waybar_icon
  if [ -f "$state_dir/waybar.css" ]; then
    touch "$state_dir/waybar.css"
  fi
}

apply_theme() {
  local theme="$1" settings
  for settings in "$gtk3" "$gtk4"; do
    mkdir -p "$(dirname "$settings")"
    if [ ! -s "$settings" ]; then
      printf '[Settings]\n' > "$settings"
    fi
    if grep -q '^gtk-icon-theme-name=' "$settings"; then
      sed -i "s|^gtk-icon-theme-name=.*|gtk-icon-theme-name=${theme}|" "$settings"
    else
      printf '\ngtk-icon-theme-name=%s\n' "$theme" >> "$settings"
    fi
  done

  if [ -f "$gtkrc2" ] && grep -q '^gtk-icon-theme-name=' "$gtkrc2"; then
    sed -i "s|^gtk-icon-theme-name=.*|gtk-icon-theme-name=\"${theme}\"|" "$gtkrc2"
  else
    printf '\ngtk-icon-theme-name="%s"\n' "$theme" >> "$gtkrc2"
  fi

  gsettings set org.gnome.desktop.interface icon-theme "$theme" || true
  if command -v kwriteconfig6 >/dev/null 2>&1; then
    kwriteconfig6 --file kdeglobals --group Icons --key Theme "$theme" >/dev/null 2>&1 || true
    for qt in qt5ct qt6ct; do
      local qt_conf="$config_dir/$qt/$qt.conf"
      mkdir -p "$(dirname "$qt_conf")"
      kwriteconfig6 --file "$qt_conf" --group Appearance --key icon_theme "$theme" >/dev/null 2>&1 || true
    done
  fi

  mkdir -p "$state_dir"
  printf '%s\n' "$theme" > "$state_file"
  refresh_icons
}

pick_theme() {
  local current choice theme menu=""
  local -a themes=()

  mapfile -t themes < <(collect_themes)
  if [ "${#themes[@]}" -eq 0 ]; then
    notify-send -a "Tema de ícones" -i "dialog-error" \
      "Nenhum tema de ícones encontrado" "Instale um pacote de ícones primeiro."
    exit 1
  fi

  current="$(current_icon_theme || true)"
  for theme in "${themes[@]}"; do
    if [ "$theme" = "$current" ]; then
      menu+="$theme  (atual)"$'\n'
    else
      menu+="$theme"$'\n'
    fi
  done

  choice="$(printf '%s' "$menu" | wildos-rofi -dmenu -no-custom -i -p "Tema de ícones")" || exit 0
  [ -n "$choice" ] || exit 0
  choice="${choice%%  (atual)}"
  apply_theme "$choice"
  notify-send -a "Tema de ícones" -i "preferences-desktop-icons" \
    "Tema de ícones alterado" "Agora: $choice (reabra os apps para aplicar)"
}

case "${1:-pick}" in
  refresh)
    refresh_icons
    ;;
  restore)
    saved="$(head -n 1 "$state_file" 2>/dev/null || true)"
    if [ -z "$saved" ]; then
      [ -f "$HOME/.local/share/icons/WildOS-Papirus/index.theme" ] || exit 0
      saved=WildOS-Papirus
    fi
    apply_theme "$saved"
    ;;
  apply)
    [ $# -eq 2 ] || { echo "Uso: wildos-icon-picker apply <tema>" >&2; exit 2; }
    apply_theme "$2"
    ;;
  pick|*)
    pick_theme
    ;;
esac
