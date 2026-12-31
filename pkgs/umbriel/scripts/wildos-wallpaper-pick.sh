case "${XDG_CURRENT_DESKTOP:-}" in [Uu]mbriel) ;; *) exit 0 ;; esac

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

dir="${1:-$HOME/GoogleDrive/Wallpapers}"
if [ ! -d "$dir" ]; then
  dir="$HOME/Pictures"
fi
if [ ! -d "$dir" ]; then
  notify-send -a "Papel de parede" -i "dialog-error" \
    "Pasta de wallpapers não encontrada" "Crie ~/GoogleDrive/Wallpapers ou passe a pasta como argumento."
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

# Mantém os nomes já em cache; calcula os hashes em lote para evitar
# abrir processos sha256sum e cut para cada imagem ao entrar no menu.
mapfile -d '' -t thumbs < <(
  printf '%s\0' "${files[@]}" | python3 -c '
import hashlib
import os
import sys

prefix = os.fsencode(sys.argv[1]) + b"/"
cache = os.fsencode(sys.argv[2])
for file in sys.stdin.buffer.read().split(b"\0")[:-1]:
    key = hashlib.sha256(file.removeprefix(prefix)).hexdigest()[:24].encode()
    sys.stdout.buffer.write(cache + b"/" + key + b".jpg\0")
' "$dir" "$cache"
)

need=()
selected=0
current="$(head -n 1 "$state_dir/wallpaper" 2>/dev/null || true)"
for index in "${!files[@]}"; do
  file="${files[index]}"
  thumb="${thumbs[index]}"
  if [ ! -s "$thumb" ] || [ "$file" -nt "$thumb" ]; then
    need+=("$file" "$thumb")
  fi
  if [ "$file" = "$current" ]; then
    selected="$index"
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
    xargs -0 -r -n2 -P "$jobs" nice -n 10 bash -c '
      file="$1"
      thumb="$2"
      tmp="$thumb.$$.tmp.jpg"
      if magick "$file" -auto-orient -thumbnail "320x180^" -gravity center \
          -extent 320x180 -quality 78 "$tmp" 2>/dev/null; then
        mv -f "$tmp" "$thumb"
      else
        rm -f "$tmp"
      fi
    ' bash
fi

# Emite o menu direto no pipe: o campo \0icon\x1f precisa do NUL real e
# variáveis do bash não podem armazenar NUL.
emit_menu() {
  local index file rel thumb
  for index in "${!files[@]}"; do
    file="${files[index]}"
    rel="${file#"$dir"/}"
    thumb="${thumbs[index]}"
    printf '%s' "$rel"
    if [ -s "$thumb" ]; then
      printf '\0icon\x1f%s' "$thumb"
    fi
    printf '\n'
  done
}

choice="$(emit_menu | wildos-rofi -dmenu -show-icons -i -p "Papel de parede" \
  -selected-row "$selected" \
  -theme-str 'window { width: 1080px; padding: 14px; }
    listview { lines: 4; columns: 3; flow: horizontal; spacing: 8px; }
    element { orientation: vertical; padding: 8px; spacing: 4px; border-radius: 14px; }
    element-icon { size: 136px; horizontal-align: 0.5; }
    element-text { horizontal-align: 0.5; }')" || exit 0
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
