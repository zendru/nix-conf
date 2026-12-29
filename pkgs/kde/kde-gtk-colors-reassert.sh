set -euo pipefail

# Só faz sentido na sessão Plasma/KWin; no Sway quem cuida das cores é o
# sway-theme (pywal).
if ! pgrep -u "${USER:-$(id -un)}" -f 'bin/kwin_wayland' >/dev/null 2>&1; then
  exit 0
fi

mkdir -p "$HOME/.config/gtk-3.0" "$HOME/.config/gtk-4.0"
/run/current-system/sw/bin/kde-material-you-gtk >/dev/null 2>&1 || true

inotifywait -m -q -e close_write -e moved_to -e create --format '%w%f' \
  "$HOME/.config/gtk-3.0" "$HOME/.config/gtk-4.0" |
while IFS= read -r path; do
  case "$path" in
    */colors.css)
      if ! grep -q 'kde-material-you-gtk:start' "$path" 2>/dev/null; then
        /run/current-system/sw/bin/kde-material-you-gtk >/dev/null 2>&1 || true
      fi
      ;;
    */gtk.css)
      if ! grep -q 'wildos-glass.css' "$path" 2>/dev/null; then
        /run/current-system/sw/bin/kde-material-you-gtk >/dev/null 2>&1 || true
      fi
      ;;
  esac
done
