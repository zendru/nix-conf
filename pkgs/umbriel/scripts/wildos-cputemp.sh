temp=""
tctl=""
tccd=""

for h in /sys/class/hwmon/hwmon*; do
  [ -r "$h/name" ] || continue
  name="$(cat "$h/name" 2>/dev/null || true)"
  [ "$name" = "k10temp" ] || continue
  for t in "$h"/temp*_input; do
    [ -r "$t" ] || continue
    val="$(cat "$t" 2>/dev/null || true)"
    case "$val" in
      ''|*[!0-9]*) continue ;;
    esac
    deg=$((val / 1000))
    label="$(cat "${t%_input}_label" 2>/dev/null || true)"
    case "$label" in
      Tctl) tctl="$deg" ;;
      Tccd1) tccd="$deg" ;;
    esac
    if [ -z "$temp" ] || [ "$label" = "Tctl" ]; then
      temp="$deg"
    fi
  done
  break
done

if [ -z "$temp" ]; then
  jq -cn '{text: "󰔏 --", tooltip: "Temperatura da CPU indisponível", class: "normal"}'
  exit 0
fi

class="normal"
if [ "$temp" -ge 85 ]; then
  class="critical"
elif [ "$temp" -ge 75 ]; then
  class="warning"
fi

tooltip="CPU: ${temp}°C"
if [ -n "$tctl" ]; then
  tooltip+=$'\n'"Tctl: ${tctl}°C"
fi
if [ -n "$tccd" ]; then
  tooltip+=$'\n'"Tccd1: ${tccd}°C"
fi

jq -cn --arg text "󰔏 ${temp}°" --arg tooltip "$tooltip" --arg class "$class" \
  '{text: $text, tooltip: $tooltip, class: $class}'
