# Aplica o wallpaper atual com transição suave via `awww` (sucessor do swww),
# mantendo fallback para `swaybg` caso o daemon não esteja disponível.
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

stop_swaybg() {
  pkill -x swaybg 2>/dev/null || true
  pkill -x '.swaybg-wrapped' 2>/dev/null || true
  for _ in $(seq 1 20); do
    if ! pgrep -x swaybg >/dev/null 2>&1 && ! pgrep -x '.swaybg-wrapped' >/dev/null 2>&1; then
      return 0
    fi
    sleep 0.05
  done
  pkill -KILL -x swaybg 2>/dev/null || true
  pkill -KILL -x '.swaybg-wrapped' 2>/dev/null || true
}

if command -v awww >/dev/null 2>&1 && [ -r "$wall" ]; then
  if ! awww query >/dev/null 2>&1; then
    systemctl --user start awww.service >/dev/null 2>&1 || true
    for _ in $(seq 1 30); do
      awww query >/dev/null 2>&1 && break
      sleep 0.1
    done
  fi

  if awww query >/dev/null 2>&1; then
    stop_swaybg
    if awww img "$wall" \
      --transition-type grow \
      --transition-duration 0.9 \
      --transition-fps 75 \
      --transition-pos "0.5,0.5" >/dev/null 2>&1; then
      exit 0
    fi
  fi
fi

# Fallback: swaybg
stop_swaybg
if [ -r "$wall" ]; then
  exec swaybg -m fill -i "$wall"
else
  exec swaybg -c '#0e1116'
fi
