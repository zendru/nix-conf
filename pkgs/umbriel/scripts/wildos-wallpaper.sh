wall=""
state_dir="${XDG_CONFIG_HOME:-$HOME/.config}/wildos"
if [ -r "$state_dir/wallpaper" ]; then
  wall="$(head -n 1 "$state_dir/wallpaper" 2>/dev/null || true)"
fi
if [ -z "$wall" ] || [ ! -r "$wall" ]; then
  wall="$(sed -n 's/^Image=file:\/\///p' "$HOME/.config/plasma-org.kde.plasma.desktop-appletsrc" 2>/dev/null | head -n 1)"
fi
if [ -z "$wall" ] || [ ! -r "$wall" ]; then
  wall="$(sed -n 's/^Image=//p' "$HOME/.config/plasma-org.kde.plasma.desktop-appletsrc" 2>/dev/null | head -n 1)"
fi
if [ -z "$wall" ] || [ ! -r "$wall" ]; then
  wall="/var/lib/sddm/wallpaper.png"
fi

pkill -x swaybg 2>/dev/null || true
if [ -r "$wall" ]; then
  exec swaybg -m fill -i "$wall"
else
  exec swaybg -c '#0e1116'
fi
