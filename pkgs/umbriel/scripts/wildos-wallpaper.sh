# Aplica o wallpaper atual com transição fade suave via `awww`,
# mantendo fallback instantâneo para `swaybg`.
wall=""
state_dir="${XDG_CONFIG_HOME:-$HOME/.config}/wildos"
if [ -r "$state_dir/wallpaper" ]; then
  wall="$(head -n 1 "$state_dir/wallpaper" 2>/dev/null || true)"
fi

stop_swaybg() {
  pgrep -x 'swaybg|\.swaybg-wrapped' >/dev/null 2>&1 || return 0
  pkill -x swaybg 2>/dev/null || true
  pkill -x '.swaybg-wrapped' 2>/dev/null || true
  for _ in $(seq 1 10); do
    pgrep -x 'swaybg|\.swaybg-wrapped' >/dev/null 2>&1 || return 0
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
      --transition-type fade \
      --transition-duration 0.35 \
      --transition-fps 75 >/dev/null 2>&1; then
      exit 0
    fi
  fi
fi

# Fallback: swaybg
old_pids="$(pgrep -x 'swaybg|\.swaybg-wrapped' 2>/dev/null || true)"
if [ -r "$wall" ]; then
  swaybg -m fill -i "$wall" >/dev/null 2>&1 &
else
  swaybg -c '#0e1116' >/dev/null 2>&1 &
fi
new_pid=$!
if [ -n "$old_pids" ]; then
  sleep 0.2
  for pid in $old_pids; do
    [ "$pid" = "$new_pid" ] && continue
    kill "$pid" 2>/dev/null || true
  done
fi
wait "$new_pid"
