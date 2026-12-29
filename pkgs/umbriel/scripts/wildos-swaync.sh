# Se já existe a instância com o nosso config/tema, não duplica. Senão,
# encerra uma instância ativada via D-Bus (sem tema) antes de subir a nossa.
if pgrep -f 'swaync -c /etc/xdg/wildos/swaync-config.json' >/dev/null 2>&1; then
  exit 0
fi
pkill -x '.swaync-wrapped' 2>/dev/null || true
sleep 0.2

# Apps abertos pelos botões do painel herdam este env.
export QT_QPA_PLATFORMTHEME=kde
style="/etc/xdg/wildos/swaync.css"
if [ -r "$HOME/.config/wildos/swaync.css" ]; then
  style="$HOME/.config/wildos/swaync.css"
fi
exec swaync -c /etc/xdg/wildos/swaync-config.json -s "$style"
