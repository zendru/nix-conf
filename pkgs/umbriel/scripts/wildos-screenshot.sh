mode="${1:-region}"

dir="${XDG_PICTURES_DIR:-}"
if [ -z "$dir" ] && command -v xdg-user-dir >/dev/null 2>&1; then
  dir="$(xdg-user-dir PICTURES 2>/dev/null || true)"
fi
[ -n "$dir" ] || dir="$HOME/Pictures"
dir="$dir/Screenshots"
mkdir -p "$dir"

file="$dir/$(date +%Y-%m-%d_%H-%M-%S).png"

case "$mode" in
  region)
    geometry="$(slurp)" || exit 0
    [ -n "$geometry" ] || exit 0
    grim -g "$geometry" "$file"
    ;;
  full)
    grim "$file"
    ;;
  edit)
    geometry="$(slurp)" || exit 0
    [ -n "$geometry" ] || exit 0
    grim -g "$geometry" - | swappy -f -
    exit 0
    ;;
  *)
    echo "Uso: wildos-screenshot {region|full|edit}" >&2
    exit 2
    ;;
esac

if command -v wl-copy >/dev/null 2>&1; then
  wl-copy --type image/png < "$file" >/dev/null 2>&1 || true
fi
notify-send -a "Captura de tela" -i "camera-photo" "Captura salva" "$file"
