config_dir="${XDG_CONFIG_HOME:-$HOME/.config}"
state_dir="$config_dir/wildos"
mkdir -p "$state_dir"

# Evita várias instâncias simultâneas (ex.: apertar Mod+Shift+B repetidamente
# enquanto as miniaturas estão sendo geradas).
lock_file="${XDG_RUNTIME_DIR:-/tmp}/wildos-wallpaper-pick.lock"
exec 9>"$lock_file"
if ! flock -n 9; then
  exit 0
fi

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

# Nome de miniatura baseado em hash do caminho relativo: evita vírgulas, pipes
# e colisões de stem (o rofi corta o caminho do ícone na vírgula).
thumb_path() {
  local rel="$1" sum
  sum="$(printf '%s' "$rel" | sha256sum | cut -c1-24)"
  printf '%s/%s.jpg' "$cache" "$sum"
}

need=()
for file in "${files[@]}"; do
  rel="${file#"$dir"/}"
  thumb="$(thumb_path "$rel")"
  if [ ! -s "$thumb" ] || [ "$file" -nt "$thumb" ]; then
    need+=("$file")
  fi
done

if [ "${#need[@]}" -gt 0 ]; then
  jobs=$(($(nproc) / 2))
  [ "$jobs" -lt 1 ] && jobs=1
  [ "$jobs" -gt 3 ] && jobs=3
  # Limita threads internas do ImageMagick (OpenMP) para não saturar a CPU
  # quando vários workers rodam ao mesmo tempo.
  export MAGICK_THREAD_LIMIT=1
  # shellcheck disable=SC2016
  printf '%s\0' "${need[@]}" |
    xargs -0 -r -I{} -P "$jobs" nice -n 10 bash -c '
      file="$1"
      dir="$2"
      cache="$3"
      rel="${file#"$dir"/}"
      sum="$(printf "%s" "$rel" | sha256sum | cut -c1-24)"
      thumb="$cache/$sum.jpg"
      tmp="$thumb.$$.tmp.jpg"
      if magick "$file" -auto-orient -thumbnail "320x180^" -gravity center \
          -extent 320x180 -quality 78 "$tmp" 2>/dev/null; then
        mv -f "$tmp" "$thumb"
      else
        rm -f "$tmp"
      fi
    ' bash {} "$dir" "$cache"
fi

# Emite o menu direto no pipe: o campo \0icon\x1f precisa do NUL real e
# variáveis do bash não podem armazenar NUL.
emit_menu() {
  local file rel thumb
  for file in "${files[@]}"; do
    rel="${file#"$dir"/}"
    thumb="$(thumb_path "$rel")"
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

# Aplica o wallpaper primeiro, num serviço transiente próprio: aparece na
# hora e não morre se o SwayNC (ou o picker) for reiniciado.
launch_wallpaper() {
  if command -v wildos-detach >/dev/null 2>&1; then
    if wildos-detach wallpaper wildos-wallpaper >/dev/null 2>&1; then
      return 0
    fi
  fi
  nohup wildos-wallpaper 9>&- >/dev/null 2>&1 &
}

launch_wallpaper
wildos-theme --force "$file"
