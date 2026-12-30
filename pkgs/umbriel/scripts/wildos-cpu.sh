stat_file="${XDG_RUNTIME_DIR:-/tmp}/wildos-cpu.stat"

read -r _ user nice system idle iowait irq softirq steal _ < /proc/stat
total=$((user + nice + system + idle + iowait + irq + softirq + steal))
idle_all=$((idle + iowait))

usage=0
if [ -r "$stat_file" ]; then
  read -r prev_total prev_idle < "$stat_file" || true
  dt=$((total - ${prev_total:-0}))
  di=$((idle_all - ${prev_idle:-0}))
  if [ "$dt" -gt 0 ]; then
    usage=$(((100 * (dt - di) + dt / 2) / dt))
  fi
fi
printf '%s %s\n' "$total" "$idle_all" > "$stat_file"
[ "$usage" -lt 0 ] && usage=0
[ "$usage" -gt 100 ] && usage=100

model="$(grep -m1 '^model name' /proc/cpuinfo 2>/dev/null | cut -d: -f2- |
  sed 's/^[[:space:]]*//; s/^AMD //; s/ [0-9]*-Core Processor//')"
[ -n "$model" ] || model="CPU"

freq_max=0
for f in /sys/devices/system/cpu/cpu[0-9]*/cpufreq/scaling_cur_freq; do
  [ -r "$f" ] || continue
  v="$(cat "$f" 2>/dev/null || true)"
  case "$v" in
    ''|*[!0-9]*) continue ;;
  esac
  if [ "$v" -gt "$freq_max" ]; then
    freq_max="$v"
  fi
done

supported_max="$(cat /sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_max_freq 2>/dev/null || echo 0)"
case "$supported_max" in
  ''|*[!0-9]*) supported_max=0 ;;
esac

to_ghz() {
  local khz="$1"
  printf '%d.%d' "$((khz / 1000000))" "$(((khz / 100000) % 10))"
}

short_model="$model"
if [[ "$model" =~ ^Ryzen\ [3579]\ ([[:alnum:]]+) ]]; then
  short_model="${BASH_REMATCH[1]}"
fi
text="󰻠 $short_model ${usage}%"
tooltip="CPU: $model"$'\n'"Uso: ${usage}%"

if [ "$freq_max" -gt 0 ]; then
  freq_text="$(to_ghz "$freq_max")GHz"
  text+=" $freq_text"
  tooltip+=$'\n'"Freq. atual (maior entre os núcleos): ${freq_text}"
fi
if [ "$supported_max" -gt 0 ]; then
  tooltip+=$'\n'"Freq. máxima suportada: $(to_ghz "$supported_max") GHz"
fi
gov="$(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor 2>/dev/null || true)"
if [ -n "$gov" ]; then
  tooltip+=$'\n'"Governor: $gov"
fi

jq -cn --arg text "$text" --arg tooltip "$tooltip" --arg class "normal" \
  '{text: $text, tooltip: $tooltip, class: $class}'
