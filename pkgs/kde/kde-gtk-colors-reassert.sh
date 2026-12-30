set -euo pipefail

[ "${XDG_CURRENT_DESKTOP:-}" = KDE ] || exit 0

config_dir="${XDG_CONFIG_HOME:-$HOME/.config}"
mkdir -p "$config_dir/gtk-3.0" "$config_dir/gtk-4.0"
kde-material-you-gtk

inotifywait -m -q -e close_write -e moved_to -e create --format '%w%f' \
  "$config_dir/gtk-3.0" "$config_dir/gtk-4.0" |
while IFS= read -r path; do
  case "$path" in
    */colors.css)
      if ! grep -q 'kde-material-you-gtk:start' "$path" 2>/dev/null; then
        kde-material-you-gtk || true
      fi
      ;;
    */gtk.css)
      if ! grep -Fxq '/* Wild OS GTK: plasma */' "$path" 2>/dev/null; then
        kde-material-you-gtk || true
      fi
      ;;
  esac
done
