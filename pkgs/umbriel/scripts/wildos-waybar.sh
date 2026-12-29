# Apps abertos pelos módulos da barra herdam este env (Qt/KDE com pywal).
export QT_QPA_PLATFORMTHEME=kde
style="/etc/xdg/waybar/style.css"
if [ -r "$HOME/.config/wildos/waybar.css" ]; then
  style="$HOME/.config/wildos/waybar.css"
fi

# Garante que o SwayNC com o tema Wild OS esteja no ar antes da Waybar;
# assim o swaync-client não ativa a instância padrão via D-Bus.
if ! pgrep -f 'swaync -c /etc/xdg/wildos/swaync-config.json' >/dev/null 2>&1; then
  nohup wildos-swaync >/dev/null 2>&1 &
  for _ in $(seq 1 20); do
    pgrep -f 'swaync -c /etc/xdg/wildos/swaync-config.json' >/dev/null 2>&1 && break
    sleep 0.15
  done
fi

pkill -x '.waybar-wrapped' 2>/dev/null || true
exec waybar -c /etc/xdg/waybar/config -s "$style"
