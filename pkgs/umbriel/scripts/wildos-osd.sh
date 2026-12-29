# Notificação flutuante (OSD) para volume, microfone e brilho usando o SwayNC.
# Usa x-canonical-private-synchronous para substituir no lugar sem empilhar e
# uma regra transient no swaync-config.json para não poluir o histórico.
action="${1:-}"

send_osd() {
  local app="$1" title="$2" body="$3" icon="$4" pct="$5"
  local bar="$pct"
  if [ "$bar" -lt 0 ]; then
    bar=0
  elif [ "$bar" -gt 100 ]; then
    bar=100
  fi
  notify-send \
    -a "$app" \
    -u low \
    -t 1500 \
    -i "$icon" \
    -h "string:x-canonical-private-synchronous:wildos-osd" \
    -h "boolean:transient:true" \
    -h "int:value:${bar}" \
    "$title" "$body"
}

show_volume() {
  local info pct muted icon
  info="$(wpctl get-volume @DEFAULT_AUDIO_SINK@ 2>/dev/null || true)"
  [ -n "$info" ] || return 0
  pct="$(LC_ALL=C awk '{ printf "%d", $2 * 100 + 0.5 }' <<<"$info")"
  case "$info" in
    *"[MUTED]"*) muted=1 ;;
    *) muted=0 ;;
  esac
  if [ "$muted" -eq 1 ]; then
    send_osd "Volume" "Silenciado" "${pct}%" "audio-volume-muted-symbolic" 0
  elif [ "$pct" -eq 0 ]; then
    send_osd "Volume" "0%" "Mínimo" "audio-volume-muted-symbolic" 0
  else
    if [ "$pct" -lt 34 ]; then
      icon="audio-volume-low-symbolic"
    elif [ "$pct" -lt 67 ]; then
      icon="audio-volume-medium-symbolic"
    else
      icon="audio-volume-high-symbolic"
    fi
    send_osd "Volume" "${pct}%" "Saída de áudio" "$icon" "$pct"
  fi
}

show_mic() {
  local info pct
  info="$(wpctl get-volume @DEFAULT_AUDIO_SOURCE@ 2>/dev/null || true)"
  [ -n "$info" ] || return 0
  pct="$(LC_ALL=C awk '{ printf "%d", $2 * 100 + 0.5 }' <<<"$info")"
  case "$info" in
    *"[MUTED]"*) send_osd "Microfone" "Silenciado" "Entrada de áudio" "microphone-sensitivity-muted-symbolic" 0 ;;
    *) send_osd "Microfone" "Ativo (${pct}%)" "Entrada de áudio" "microphone-sensitivity-high-symbolic" "$pct" ;;
  esac
}

show_brightness() {
  local max cur pct
  max="$(brightnessctl -c backlight max 2>/dev/null || true)"
  cur="$(brightnessctl -c backlight get 2>/dev/null || true)"
  [ -n "$max" ] && [ -n "$cur" ] && [ "$max" -gt 0 ] || return 0
  pct=$((cur * 100 / max))
  send_osd "Brilho" "${pct}%" "Tela" "display-brightness-symbolic" "$pct"
}

case "$action" in
  vol-up)
    wpctl set-volume -l 1.5 @DEFAULT_AUDIO_SINK@ 5%+
    show_volume
    ;;
  vol-down)
    wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%-
    show_volume
    ;;
  vol-mute)
    wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle
    show_volume
    ;;
  mic-mute)
    wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle
    show_mic
    ;;
  bright-up)
    brightnessctl -c backlight set 5%+ >/dev/null 2>&1 || true
    show_brightness
    ;;
  bright-down)
    brightnessctl -c backlight set 5%- >/dev/null 2>&1 || true
    show_brightness
    ;;
  *)
    printf 'uso: wildos-osd {vol-up|vol-down|vol-mute|mic-mute|bright-up|bright-down}\n' >&2
    exit 2
    ;;
esac
