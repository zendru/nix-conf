# Apps abertos pelos módulos da barra herdam este env (Qt/KDE com pywal).
export QT_QPA_PLATFORMTHEME=kde
style="/etc/xdg/waybar/style.css"
if [ -r "$HOME/.config/wildos/waybar.css" ]; then
  style="$HOME/.config/wildos/waybar.css"
fi

sni_items() {
  busctl --user get-property org.kde.StatusNotifierWatcher \
    /StatusNotifierWatcher org.kde.StatusNotifierWatcher \
    RegisteredStatusNotifierItems 2>/dev/null |
    sed -E 's/^as [0-9]+ ?//' | tr -d '"' || true
}

register_sni_items() {
  local items="$1" item svc current
  local -a items_arr=()
  [ -n "$items" ] || return 0
  read -r -a items_arr <<< "$items"
  for item in "${items_arr[@]}"; do
    svc="${item%%/*}"
    busctl --user status "$svc" >/dev/null 2>&1 || continue
    current="$(sni_items)"
    case " $current " in
      *" $item "*) continue ;;
    esac
    busctl --user call org.kde.StatusNotifierWatcher \
      /StatusNotifierWatcher org.kde.StatusNotifierWatcher \
      RegisterStatusNotifierItem s "$svc" >/dev/null 2>&1 || true
  done
}

# Garante que o SwayNC com o tema Wild OS esteja no ar antes da Waybar;
# assim o swaync-client não ativa a instância padrão via D-Bus.
if ! pgrep -f 'swaync -c /etc/xdg/wildos/swaync-config.json' >/dev/null 2>&1; then
  nohup wildos-swaync >/dev/null 2>&1 &
  for _ in $(seq 1 20); do
    pgrep -f 'swaync -c /etc/xdg/wildos/swaync-config.json' >/dev/null 2>&1 && break
    sleep 0.15
  done
fi

# A Waybar é dona do StatusNotifierWatcher; vários apps só se registram uma vez
# e não voltam sozinhos quando ela reinicia. Guarda os itens atuais e
# re-registra no watcher novo depois que a barra sobe.
old_sni="$(sni_items)"
pkill -x '.waybar-wrapped' 2>/dev/null || true
for ((i = 0; i < 20; i++)); do
  pgrep -x '.waybar-wrapped' >/dev/null 2>&1 || break
  sleep 0.1
done

waybar -c /etc/xdg/waybar/config -s "$style" &
waybar_pid=$!

for ((i = 0; i < 50; i++)); do
  busctl --user get-property org.kde.StatusNotifierWatcher \
    /StatusNotifierWatcher org.kde.StatusNotifierWatcher \
    IsStatusNotifierHostRegistered 2>/dev/null | grep -q 'true' && break
  sleep 0.1
done
sleep 0.2
register_sni_items "$old_sni"

wait "$waybar_pid"
