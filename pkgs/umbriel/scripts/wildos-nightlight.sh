# Alterna filtro de luz quente (wlsunset) usado pelo botão do painel do SwayNC.
action="${1:-status}"
unit="wildos-wlsunset.service"

is_on() {
  systemctl --user is-active --quiet "$unit" 2>/dev/null \
    || pgrep -x wlsunset >/dev/null 2>&1 \
    || pgrep -x '.wlsunset-wrapp' >/dev/null 2>&1
}

stop_nightlight() {
  systemctl --user stop "$unit" >/dev/null 2>&1 || true
  pkill -x wlsunset >/dev/null 2>&1 || true
  pkill -x '.wlsunset-wrapp' >/dev/null 2>&1 || true
}

start_nightlight() {
  stop_nightlight
  wlsunset_bin="$(command -v wlsunset)" || exit 1
  # Usa faixa fixa quente (3800–3900 K) para dar feedback visual imediato ao
  # ativar em qualquer horário; coordenadas de Belém (America/Belem).
  systemd-run --user --collect --quiet \
    --unit="wildos-wlsunset" \
    --description="Wild OS: Luz noturna (wlsunset)" \
    --setenv="WAYLAND_DISPLAY=${WAYLAND_DISPLAY:-wayland-0}" \
    --setenv="XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}" \
    -- "$wlsunset_bin" -l -1.46 -L -48.49 -t 3800 -T 3900 >/dev/null 2>&1 || true
}

case "$action" in
  toggle)
    if [ "${SWAYNC_TOGGLE_STATE:-}" = "true" ]; then
      start_nightlight
    elif [ "${SWAYNC_TOGGLE_STATE:-}" = "false" ]; then
      stop_nightlight
    elif is_on; then
      stop_nightlight
    else
      start_nightlight
    fi
    ;;
  status)
    if is_on; then
      printf 'true\n'
    else
      printf 'false\n'
    fi
    ;;
  *)
    printf 'uso: wildos-nightlight {toggle|status}\n' >&2
    exit 2
    ;;
esac
