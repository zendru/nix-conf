config_dir="${XDG_CONFIG_HOME:-$HOME/.config}"
state_dir="$config_dir/wildos"
mkdir -p "$state_dir"

dir="${1:-$HOME/MEGA/Wallpapers}"
if [ ! -d "$dir" ]; then
  dir="$HOME/Pictures"
fi
if [ ! -d "$dir" ]; then
  notify-send -a "Papel de parede" -i "dialog-error" \
    "Pasta de wallpapers não encontrada" "Crie ~/MEGA/Wallpapers ou passe a pasta como argumento."
  exit 1
fi

files=()
while IFS= read -r -d '' file; do
  files+=("$file")
done < <(find "$dir" -maxdepth 2 -type f \( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' -o -iname '*.webp' \) -print0 | sort -z)

if [ "${#files[@]}" -eq 0 ]; then
  notify-send -a "Papel de parede" -i "dialog-error" "Nenhum wallpaper encontrado" "$dir"
  exit 1
fi

cache="${XDG_CACHE_HOME:-$HOME/.cache}/wildos/wallpaper-thumbs"
mkdir -p "$cache"

need=()
for file in "${files[@]}"; do
  base="${file##*/}"
  stem="${base%.*}"
  thumb="$cache/$stem.jpg"
  if [ ! -s "$thumb" ] || [ "$file" -nt "$thumb" ]; then
    need+=("$file")
  fi
done

if [ "${#need[@]}" -gt 0 ]; then
  # shellcheck disable=SC2016
  printf '%s\0' "${need[@]}" |
    xargs -0 -r -I{} -P "$(nproc)" bash -c '
      file="$1"
      cache="$2"
      base="${file##*/}"
      stem="${base%.*}"
      magick "$file" -auto-orient -thumbnail "320x180^" -gravity center \
        -extent 320x180 -quality 78 "$cache/$stem.jpg" 2>/dev/null || true
    ' bash {} "$cache"
fi

# Emite o menu direto no pipe: o campo \0icon\x1f precisa do NUL real e
# variáveis do bash não podem armazenar NUL.
emit_menu() {
  local file rel base stem thumb
  for file in "${files[@]}"; do
    rel="${file#"$dir"/}"
    base="${file##*/}"
    stem="${base%.*}"
    thumb="$cache/$stem.jpg"
    printf '%s' "$rel"
    if [ -s "$thumb" ]; then
      printf '\0icon\x1f%s' "$thumb"
    fi
    printf '\n'
  done
}

choice="$(emit_menu | wildos-rofi -dmenu -show-icons -i -p "Papel de parede" \
  -theme-str 'window { width: 900px; padding: 12px; } listview { lines: 6; columns: 3; spacing: 2px; } element { padding: 6px 8px; border-radius: 14px; } element-icon { size: 104px; }')" || exit 0
[ -n "$choice" ] || exit 0

file="$dir/$choice"
[ -r "$file" ] || exit 1

printf '%s\n' "$file" > "$state_dir/wallpaper"
wildos-theme --force "$file"
nohup wildos-wallpaper >/dev/null 2>&1 &
