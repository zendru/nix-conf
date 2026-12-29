# Apps abertos pelo rofi herdam este env (Qt/KDE com o esquema pywal).
export QT_QPA_PLATFORMTHEME=kde
args=(-config /etc/xdg/rofi/config.rasi -hover-select)
if [ -r "$HOME/.config/wildos/rofi.rasi" ]; then
  args+=(-theme "$HOME/.config/wildos/rofi.rasi")
fi
exec rofi "${args[@]}" "$@"
