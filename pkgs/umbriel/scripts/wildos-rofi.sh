# Apps Qt abertos pelo rofi usam a paleta própria do Umbriel.
export QT_QPA_PLATFORMTHEME=umbriel
args=(-config /etc/xdg/rofi/config.rasi -hover-select)
state="${XDG_CONFIG_HOME:-$HOME/.config}/wildos/icon-theme"
if [ -r "$state" ] && read -r icons < "$state" && [ -n "$icons" ]; then
  args+=(-icon-theme "$icons")
fi
if [ -r "$HOME/.config/wildos/rofi.rasi" ]; then
  args+=(-theme "$HOME/.config/wildos/rofi.rasi")
fi
exec rofi "${args[@]}" "$@"
