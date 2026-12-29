choice="$(cliphist list | wildos-rofi -dmenu -i -p "Clipboard")" || exit 0
[ -n "$choice" ] || exit 0
printf '%s' "$choice" | cliphist decode | wl-copy
