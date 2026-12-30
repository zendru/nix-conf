case "${1:-status}" in
  toggle) exec playerctl play-pause ;;
  next) exec playerctl next ;;
  previous) exec playerctl previous ;;
esac

status="$(playerctl status 2>/dev/null || true)"

if [ -z "$status" ] || [ "$status" = "Stopped" ]; then
  jq -cn '{text: "", tooltip: "Nenhuma música tocando", class: "stopped"}'
  exit 0
fi

case "$status" in
  Playing)
    icon="󰏤"
    class="playing"
    ;;
  Paused)
    icon="󰐊"
    class="paused"
    ;;
  *)
    jq -cn '{text: "", tooltip: "Nenhuma música tocando", class: "stopped"}'
    exit 0
    ;;
esac

artist="$(playerctl metadata artist 2>/dev/null || true)"
title="$(playerctl metadata title 2>/dev/null || true)"
if [ -n "$artist" ] && [ -n "$title" ]; then
  track="$artist — $title"
elif [ -n "$title" ]; then
  track="$title"
elif [ -n "$artist" ]; then
  track="$artist"
else
  track="Tocando"
fi

max=32
display="$track"
if [ "${#display}" -gt "$max" ]; then
  display="${display:0:$((max - 1))}…"
fi

text="$icon $display"
tooltip="$track"$'\n'"Estado: $status"
jq -cn --arg text "$text" --arg tooltip "$tooltip" --arg class "$class" \
  '{text: $text, tooltip: $tooltip, class: $class}'
