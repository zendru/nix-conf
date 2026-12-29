rofi_cmd=(wildos-rofi -dmenu -i -p "Modo de desempenho")

profile_name() {
  case "$1" in
    performance) echo "Desempenho" ;;
    balanced) echo "Equilibrado" ;;
    power-saver) echo "Economia de energia" ;;
    *) echo "$1" ;;
  esac
}

profile_icon() {
  case "$1" in
    performance) echo "󰓅" ;;
    balanced) echo "󰗑" ;;
    power-saver) echo "󰌪" ;;
    *) echo "󰗑" ;;
  esac
}

status() {
  local profile label icon tooltip
  profile="$(powerprofilesctl get 2>/dev/null || echo balanced)"
  label="$(profile_name "$profile")"
  icon="$(profile_icon "$profile")"
  tooltip="Perfil de energia: $label"$'\n'"CPU/epp e scx_lavd seguem o PPD."$'\n'"Clique: escolher · clique direito: alternar"
  jq -cn --arg text "$icon" --arg tooltip "$tooltip" --arg class "$profile" \
    '{text: $text, tooltip: $tooltip, class: $class}'
}

refresh_waybar() {
  local pid
  for pid in $(pgrep -x '.waybar-wrapped' 2>/dev/null); do
    kill -RTMIN+8 "$pid" 2>/dev/null || true
  done
}

is_performance() {
  local current
  current="$(powerprofilesctl get 2>/dev/null || echo balanced)"
  if [ "$current" = "performance" ]; then
    echo true
  else
    echo false
  fi
}

set_profile() {
  local profile="$1" label icon
  case "$profile" in
    performance|balanced|power-saver) ;;
    *) echo "Perfil inválido: $profile" >&2; exit 1 ;;
  esac
  label="$(profile_name "$profile")"
  icon="$(profile_icon "$profile")"
  if powerprofilesctl set "$profile"; then
    refresh_waybar
    notify-send -a "Modo de desempenho" -i "power-profile-$profile-symbolic" \
      "Perfil alterado" "Agora: $label"
  else
    notify-send -a "Modo de desempenho" -i "dialog-error" \
      "Falha ao alterar perfil" "Não foi possível ativar: $label"
    exit 1
  fi
}

menu() {
  local current choice
  current="$(powerprofilesctl get 2>/dev/null || echo balanced)"
  choice="$(printf '%s\n' \
    "󰓅  Desempenho|performance" \
    "󰗑  Equilibrado|balanced" \
    "󰌪  Economia de energia|power-saver" |
    "${rofi_cmd[@]}")" || exit 0
  [ -n "$choice" ] || exit 0
  set_profile "${choice##*|}"
}

toggle() {
  local current
  current="$(powerprofilesctl get 2>/dev/null || echo balanced)"
  if [ "$current" = "performance" ]; then
    set_profile balanced
  else
    set_profile performance
  fi
}

case "${1:-status}" in
  status) status ;;
  is-performance) is_performance ;;
  menu) menu ;;
  toggle) toggle ;;
  set)
    [ $# -eq 2 ] || { echo "Uso: wildos-perf set <performance|balanced|power-saver>" >&2; exit 2; }
    set_profile "$2"
    ;;
  *)
    echo "Uso: wildos-perf {status|is-performance|menu|toggle|set <perfil>}" >&2
    exit 2
    ;;
esac
