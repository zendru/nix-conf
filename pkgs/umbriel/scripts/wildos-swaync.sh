# Inicia o SwayNC pelo unit do systemd (swaync.service), que usa este mesmo
# script com --daemon para aplicar o config/tema Wild OS também quando o
# serviço for ativado via D-Bus (ex.: swaync-client da Waybar).
if [ "${1:-}" != "--daemon" ]; then
  exec systemctl --user start swaync.service
fi

# Apps abertos pelos botões do painel herdam este env.
export QT_QPA_PLATFORMTHEME=umbriel
style="/etc/xdg/wildos/swaync.css"
if [ -r "$HOME/.config/wildos/swaync.css" ]; then
  style="$HOME/.config/wildos/swaync.css"
fi
exec swaync -c /etc/xdg/wildos/swaync-config.json -s "$style"
