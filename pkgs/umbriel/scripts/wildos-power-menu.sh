choice="$(printf '%s\n' \
  "󰌾  Bloquear tela" \
  "󰍃  Sair da sessão" \
  "󰒲  Suspender" \
  "󰜉  Reiniciar" \
  "󰐥  Desligar" |
  wildos-rofi -dmenu -i -p "Sessão")" || exit 0

[ -n "$choice" ] || exit 0

case "$choice" in
  *Bloquear*) exec swaylock -f -c 0b0e14 ;;
  *Sair*) exec umbriel msg session-quit skip-confirmation ;;
  *Suspender*) exec systemctl suspend ;;
  *Reiniciar*) exec systemctl reboot ;;
  *Desligar*) exec systemctl poweroff ;;
  *) exit 0 ;;
esac
