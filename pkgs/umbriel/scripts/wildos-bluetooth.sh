# Controle de Bluetooth usado pelo botão do painel do SwayNC.
# Evita aspas aninhadas (`sh -c '...'`) no JSON do SwayNC, que quebravam o
# comando e geravam "EOF inesperado" no journal.
action="${1:-status}"

case "$action" in
  toggle)
    if [ "${SWAYNC_TOGGLE_STATE:-false}" = "true" ]; then
      timeout 2 bluetoothctl power on >/dev/null 2>&1 || true
    else
      timeout 2 bluetoothctl power off >/dev/null 2>&1 || true
    fi
    ;;
  status)
    if timeout 1 bluetoothctl show 2>/dev/null | grep -q 'Powered: yes'; then
      printf 'true\n'
    else
      printf 'false\n'
    fi
    ;;
  *)
    printf 'uso: wildos-bluetooth {toggle|status}\n' >&2
    exit 2
    ;;
esac
