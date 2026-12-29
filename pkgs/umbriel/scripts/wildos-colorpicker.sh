# Conta-gotas de cor (hyprpicker): copia o #hex e mostra preview na notificação.
color="$(hyprpicker -a 2>/dev/null | head -n 1 || true)"
[ -n "$color" ] || exit 0

swatch=""
if command -v magick >/dev/null 2>&1; then
  tmp="${XDG_RUNTIME_DIR:-/tmp}/wildos-colorpicker.png"
  if magick -size 64x64 "xc:${color}" -bordercolor "#00000044" -border 2 "$tmp" 2>/dev/null; then
    swatch="$tmp"
  fi
fi

if [ -n "$swatch" ]; then
  notify-send -a "Cor" -u low -t 3000 -i "$swatch" "Cor copiada" "$color"
else
  notify-send -a "Cor" -u low -t 3000 -i "color-picker" "Cor copiada" "$color"
fi
