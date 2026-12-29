# Bloqueio de tela no estilo Wild OS: usa hyprlock (relógio grande, data,
# saudação, blur no wallpaper e cores do pywal), com fallback para swaylock.
config_dir="${XDG_CONFIG_HOME:-$HOME/.config}"
state_dir="$config_dir/wildos"

current_wallpaper() {
  local wall=""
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
  printf '%s\n' "$wall"
}

# Fallbacks iguais aos de modules/desktop/umbriel.nix.
bg="#12141a"
bg_alt="#1d2029"
fg="#e6e1e5"
accent="#8ab4f8"
urgent="#f28b82"
green="#81c995"
yellow="#ffd6a5"
dim="#9aa0a6"

colors_file="$HOME/.cache/wal/colors.json"
if [ -r "$colors_file" ]; then
  mapfile -t wal_colors < <(
    jq -r '[
      .special.background,
      .special.foreground,
      .colors.color4,
      .colors.color1,
      .colors.color2,
      .colors.color3,
      .colors.color8,
      .colors.color0
    ] | .[]' "$colors_file" 2>/dev/null || true
  )
  if [ "${#wal_colors[@]}" -eq 8 ] && [ -n "${wal_colors[0]:-}" ] && [ -n "${wal_colors[2]:-}" ]; then
    bg="${wal_colors[0]}"
    fg="${wal_colors[1]}"
    accent="${wal_colors[2]}"
    urgent="${wal_colors[3]}"
    green="${wal_colors[4]}"
    yellow="${wal_colors[5]}"
    dim="${wal_colors[6]}"
    bg_alt="${wal_colors[7]}"
  fi
fi

# swaylock espera rrggbb[aa] sem '#'; hyprlock usa rgba(rrggbbaa) ou rgb(rrggbb).
hexa() {
  local color="${1#\#}${2:-ff}"
  printf '%s' "${color,,}"
}

hex_bare() {
  local color="${1#\#}"
  printf '%s' "${color,,}"
}

wall="$(current_wallpaper)"

if command -v hyprlock >/dev/null 2>&1; then
  # Evita abrir duas instâncias se o usuário apertar o atalho mais de uma vez.
  if pgrep -x hyprlock >/dev/null 2>&1 || pgrep -x '.hyprlock-wrapp' >/dev/null 2>&1; then
    exit 0
  fi

  conf="${XDG_RUNTIME_DIR:-/tmp}/wildos-hyprlock.conf"
  bg_rgb="$(hex_bare "$bg")"
  bg_alt_rgb="$(hex_bare "$bg_alt")"
  fg_rgb="$(hex_bare "$fg")"
  accent_rgb="$(hex_bare "$accent")"
  urgent_rgb="$(hex_bare "$urgent")"
  green_rgb="$(hex_bare "$green")"
  yellow_rgb="$(hex_bare "$yellow")"

  {
    cat <<EOF
general {
  hide_cursor = true
  grace = 0
}

background {
  monitor =
EOF
    if [ -n "$wall" ] && [ -r "$wall" ]; then
      printf '  path = %s\n' "$wall"
    else
      printf '  color = rgb(%s)\n' "$bg_rgb"
    fi
    cat <<EOF
  blur_passes = 3
  blur_size = 6
  noise = 0.02
  contrast = 0.92
  brightness = 0.72
  vibrancy = 0.18
}

label {
  monitor =
  text = \$TIME
  color = rgba(${fg_rgb}ee)
  font_size = 86
  font_family = JetBrainsMono Nerd Font Propo
  position = 0, 120
  halign = center
  valign = center
  shadow_passes = 2
  shadow_size = 4
  shadow_color = rgba(00000066)
}

label {
  monitor =
  text = cmd[update:60000] LC_TIME=pt_BR.UTF-8 date +"%A, %d de %B"
  color = rgba(${accent_rgb}ff)
  font_size = 20
  font_family = JetBrainsMono Nerd Font Propo
  position = 0, 48
  halign = center
  valign = center
}

label {
  monitor =
  text = Olá, ${USER:-Yuhw}
  color = rgba(${fg_rgb}b3)
  font_size = 15
  font_family = JetBrainsMono Nerd Font Propo
  position = 0, -34
  halign = center
  valign = center
}

input-field {
  monitor =
  size = 300, 48
  outline_thickness = 2
  dots_size = 0.28
  dots_spacing = 0.25
  dots_center = true
  outer_color = rgb(${accent_rgb})
  inner_color = rgba(${bg_alt_rgb}cc)
  font_color = rgb(${fg_rgb})
  check_color = rgb(${green_rgb})
  fail_color = rgb(${urgent_rgb})
  capslock_color = rgb(${yellow_rgb})
  fade_on_empty = false
  placeholder_text = <i>Digite a senha...</i>
  fail_text = <i>\$FAIL <b>(\$ATTEMPTS)</b></i>
  rounding = -1
  position = 0, -86
  halign = center
  valign = center
}
EOF
  } > "$conf"
  exec hyprlock --config "$conf"
fi

# Fallback: swaylock
args=(
  --daemonize
  --indicator-idle-visible
  --show-keyboard-layout
  --show-failed-attempts
  --font "JetBrainsMono Nerd Font Propo"
  --font-size 16
  --indicator-radius 84
  --indicator-thickness 8
  --inside-color "$(hexa "$bg" e6)"
  --inside-ver-color "$(hexa "$bg_alt" e6)"
  --inside-wrong-color "$(hexa "$bg_alt" e6)"
  --inside-caps-lock-color "$(hexa "$bg_alt" e6)"
  --inside-clear-color "$(hexa "$bg_alt" e6)"
  --ring-color "$(hexa "$accent")"
  --ring-ver-color "$(hexa "$green")"
  --ring-clear-color "$(hexa "$green")"
  --ring-wrong-color "$(hexa "$urgent")"
  --ring-caps-lock-color "$(hexa "$yellow")"
  --line-color "$(hexa "$dim" 99)"
  --line-ver-color "$(hexa "$green" 99)"
  --line-clear-color "$(hexa "$green" 99)"
  --line-wrong-color "$(hexa "$urgent" 99)"
  --line-caps-lock-color "$(hexa "$yellow" 99)"
  --key-hl-color "$(hexa "$accent")"
  --bs-hl-color "$(hexa "$urgent")"
  --caps-lock-key-hl-color "$(hexa "$yellow")"
  --caps-lock-bs-hl-color "$(hexa "$urgent")"
  --separator-color "$(hexa "$dim" 66)"
  --text-color "$(hexa "$fg")"
  --text-ver-color "$(hexa "$fg")"
  --text-clear-color "$(hexa "$fg")"
  --text-wrong-color "$(hexa "$fg")"
  --text-caps-lock-color "$(hexa "$yellow")"
  --layout-bg-color "$(hexa "$bg_alt" d9)"
  --layout-border-color "$(hexa "$accent" cc)"
  --layout-text-color "$(hexa "$fg")"
)

if [ -n "$wall" ] && [ -r "$wall" ]; then
  args+=(--image "$wall" --scaling fill)
else
  args+=(--color "$(hexa "$bg")")
fi

exec swaylock "${args[@]}"
