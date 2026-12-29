# Indicador de gravação (gpu-screen-recorder) para a Waybar.
pidfile="${XDG_RUNTIME_DIR:-/tmp}/gsr-recording.pid"

if [ -r "$pidfile" ]; then
  pid="$(cat "$pidfile" 2>/dev/null || true)"
  if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
    printf '{"text":"󰑊 REC","tooltip":"Gravação em andamento — clique para parar","class":"recording"}\n'
    exit 0
  fi
fi

printf '{"text":"","class":"idle"}\n'
