state_dir="${XDG_RUNTIME_DIR:-/tmp}/wildos"
pid_file="$state_dir/power-countdown.pid"
mkdir -p "$state_dir"

cancel_pending() {
  if [ -r "$pid_file" ]; then
    local old_pid
    old_pid="$(head -n 1 "$pid_file" 2>/dev/null || true)"
    if [ -n "$old_pid" ] && kill -0 "$old_pid" 2>/dev/null; then
      kill "$old_pid" 2>/dev/null || true
      rm -f "$pid_file"
      notify-send -r 9104 -a "Sessão" -i "dialog-information" \
        "Ação cancelada" "O desligamento/reinício agendado foi cancelado."
      return 0
    fi
    rm -f "$pid_file"
  fi
  return 1
}

run_countdown() {
  local action="$1" label="$2" icon="$3"
  printf '%s\n' "$$" > "$pid_file"
  trap 'rm -f "$pid_file"' EXIT

  # Emite uma notificação interativa em paralelo para permitir cancelar com 1 clique
  (
    res="$(notify-send -r 9104 -a "Sessão" -u critical -i "$icon" -t 15500 \
      -A "cancel=Cancelar" \
      "$label em 15s" "Sincronizando discos. Clique em Cancelar para abortar." 2>/dev/null || true)"
    if [ "$res" = "cancel" ]; then
      kill "$$" 2>/dev/null || true
    fi
  ) &
  local notif_pid=$!

  sync &

  local sec=15
  while [ "$sec" -gt 0 ]; do
    sleep 1
    sec=$((sec - 1))
    if [ "$sec" -gt 0 ] && { [ $((sec % 5)) -eq 0 ] || [ "$sec" -le 3 ]; }; then
      notify-send -r 9104 -a "Sessão" -u critical -i "$icon" -t 3000 \
        "$label em ${sec}s" "Clique em Cancelar ou abra o menu novamente para abortar." >/dev/null 2>&1 || true
    fi
  done

  kill "$notif_pid" 2>/dev/null || true
  rm -f "$pid_file"
  sync
  exec systemctl "$action"
}

if cancel_pending; then
  exit 0
fi

choice="$(printf '%s\n' \
  "󰌾  Bloquear tela" \
  "󰍃  Sair da sessão" \
  "󰒲  Suspender" \
  "󰜉  Reiniciar (15s)" \
  "󰐥  Desligar (15s)" |
  wildos-rofi -dmenu -i -p "Sessão")" || exit 0

[ -n "$choice" ] || exit 0

case "$choice" in
  *Bloquear*) exec wildos-lock ;;
  *Sair*) exec umbriel msg session-quit skip-confirmation ;;
  *Suspender*) sync; exec systemctl suspend ;;
  *Reiniciar*) run_countdown reboot "Reiniciando" "system-reboot" ;;
  *Desligar*) run_countdown poweroff "Desligando" "system-shutdown" ;;
  *) exit 0 ;;
esac

