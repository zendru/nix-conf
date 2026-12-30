history="$(cliphist list 2>/dev/null)" || history=""
if [ -z "$history" ]; then
  printf 'O histórico está vazio.\n' | wildos-rofi -dmenu -no-custom \
    -p "Área de transferência" || true
  exit 0
fi
choice="$(printf '%s\n' "$history" | wildos-rofi -dmenu -no-custom -i -p "Área de transferência")" || exit 0
[ -n "$choice" ] || exit 0
printf '%s' "$choice" | cliphist decode | wl-copy
