declare -A gpu_busy=()
declare -A gpu_temp=()
declare -A gpu_used=()
declare -A gpu_total=()

for dev in /sys/class/drm/card*/device; do
  [ -r "$dev/vendor" ] || continue
  vendor="$(cat "$dev/vendor" 2>/dev/null || true)"
  device="$(cat "$dev/device" 2>/dev/null || true)"
  case "${vendor}:${device}" in
    0x1002:0x7480) label="7600" ;;
    0x1002:0x7340) label="5500" ;;
    *) continue ;;
  esac

  gpu_busy[$label]="$(cat "$dev/gpu_busy_percent" 2>/dev/null || echo 0)"
  for t in "$dev"/hwmon/hwmon*/temp1_input; do
    if [ -r "$t" ]; then
      gpu_temp[$label]="$(( $(cat "$t") / 1000 ))"
      break
    fi
  done
  gpu_used[$label]="$(cat "$dev/mem_info_vram_used" 2>/dev/null || echo 0)"
  gpu_total[$label]="$(cat "$dev/mem_info_vram_total" 2>/dev/null || echo 1)"
done

text_primary=""
text_secondary=""
tooltip=""
newline=$'\n'

for label in 7600 5500; do
  [ -n "${gpu_busy[$label]:-}" ] || continue
  busy="${gpu_busy[$label]}"
  temp="${gpu_temp[$label]:-}"
  used="${gpu_used[$label]:-0}"
  total="${gpu_total[$label]:-1}"

  part="󰢮 $label ${busy}%"
  if [ -n "$temp" ]; then
    part+=" ${temp}°"
  fi
  if [ "$label" = "7600" ]; then
    text_primary="$part"
  elif [ "$busy" -gt 0 ] 2>/dev/null; then
    text_secondary="$part"
  fi

  vram="$(awk -v u="$used" -v t="$total" 'BEGIN { printf "%.1f/%.1f GiB", u / 1073741824, t / 1073741824 }')"
  line="GPU RX $label: ${busy}%"
  if [ -n "$temp" ]; then
    line+=" · ${temp}°C"
  fi
  line+=" · VRAM $vram"
  tooltip+="${tooltip:+$newline}$line"
done

text="$text_primary"
if [ -n "$text_secondary" ]; then
  text+="${text:+ · }$text_secondary"
fi
if [ -z "$text" ]; then
  text="󰢮 GPU --"
  tooltip="Nenhuma GPU AMD encontrada"
fi

jq -cn --arg text "$text" --arg tooltip "$tooltip" --arg class "gpus" \
  '{text: $text, tooltip: $tooltip, class: $class}'
