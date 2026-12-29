# Seletor de emojis/símbolos no Rofi usando o tema pywal atual.
theme="/etc/xdg/rofi/wildos.rasi"
if [ -r "$HOME/.config/wildos/rofi.rasi" ]; then
  theme="$HOME/.config/wildos/rofi.rasi"
fi
exec rofimoji \
  --selector rofi \
  --action copy \
  --skin-tone neutral \
  --selector-args "-config /etc/xdg/rofi/config.rasi -theme $theme -p Emoji"
