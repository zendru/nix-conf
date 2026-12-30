set -euo pipefail

[ "${XDG_CURRENT_DESKTOP:-}" = KDE ] || exit 0

config_dir="${XDG_CONFIG_HOME:-$HOME/.config}"
gtk3="$config_dir/gtk-3.0"
gtk4="$config_dir/gtk-4.0"
mkdir -p "$gtk3" "$gtk4"

exec 9>"${XDG_RUNTIME_DIR:-$config_dir}/kde-material-you-gtk.lock"
flock 9

# O GTK usa arquivos globais por usuário. Restaura os imports e a escolha
# de ícones do Plasma mesmo antes de o Material You gerar um JSON novo.
icon_theme="$(kreadconfig6 --group Icons --key Theme --default breeze-dark)"
for dir in "$gtk3" "$gtk4"; do
  settings="$dir/settings.ini"
  if [ ! -s "$settings" ]; then
    printf '[Settings]\n' > "$settings"
  fi
  if ! grep -Fxq "gtk-icon-theme-name=$icon_theme" "$settings"; then
    if grep -q '^gtk-icon-theme-name=' "$settings"; then
      sed -i "s/^gtk-icon-theme-name=.*/gtk-icon-theme-name=$icon_theme/" "$settings"
    else
      printf '\ngtk-icon-theme-name=%s\n' "$icon_theme" >> "$settings"
    fi
  fi
  wildos-gtk-session-css plasma "$dir"
done

user="${USER:-$(id -un)}"
json="${TMPDIR:-/tmp}/kde-material-you-colors-${user}.json"

if [ ! -r "$json" ]; then
  exit 0
fi

IFS=$'\t' read -r primary on_primary accent surface surface_container_low \
  surface_container surface_container_high surface_container_highest \
  on_surface on_surface_variant outline outline_variant error on_error < <(
  jq -r '[
    .schemes.dark.primary,
    .schemes.dark.onPrimary,
    (.schemes.dark.primaryFixed // .schemes.dark.primary),
    .schemes.dark.surface,
    .schemes.dark.surfaceContainerLow,
    .schemes.dark.surfaceContainer,
    .schemes.dark.surfaceContainerHigh,
    .schemes.dark.surfaceContainerHighest,
    .schemes.dark.onSurface,
    .schemes.dark.onSurfaceVariant,
    .schemes.dark.outline,
    .schemes.dark.outlineVariant,
    .schemes.dark.error,
    .schemes.dark.onError
  ] | @tsv' "$json"
)

# Cores extras para a paleta ANSI do kitty.
IFS=$'\t' read -r secondary tertiary primary_fixed tertiary_container \
  secondary_fixed on_primary_container on_secondary_container \
  on_tertiary_container on_error_container < <(
  jq -r '[
    .schemes.dark.secondary,
    .schemes.dark.tertiary,
    .schemes.dark.primaryFixed,
    .schemes.dark.tertiaryContainer,
    .schemes.dark.secondaryFixed,
    .schemes.dark.onPrimaryContainer,
    .schemes.dark.onSecondaryContainer,
    .schemes.dark.onTertiaryContainer,
    .schemes.dark.onErrorContainer
  ] | @tsv' "$json"
)

if [ -z "${primary:-}" ] || [ -z "${on_primary:-}" ] ||
  [ -z "${surface:-}" ] || [ -z "${surface_container:-}" ] ||
  [ -z "${on_surface:-}" ]; then
  echo "kde-material-you-gtk: could not read palette colors from $json" >&2
  exit 0
fi

accent="${accent:-$primary}"

install -m644 @WILDOS_GLASS@/share/wildos-glass/gtk3.css "$gtk3/wildos-glass.css"
install -m644 @WILDOS_GLASS@/share/wildos-glass/gtk4.css "$gtk4/wildos-glass.css"

old_mtime3="$(stat -c %y "$gtk3/colors.css" 2>/dev/null || true)"
old_mtime4="$(stat -c %y "$gtk4/colors.css" 2>/dev/null || true)"

defs="@define-color accent_bg_color $primary;
@define-color accent_fg_color $on_primary;
@define-color accent_color $accent;
@define-color destructive_bg_color $error;
@define-color destructive_fg_color $on_error;
@define-color destructive_color $error;
@define-color error_bg_color $error;
@define-color error_fg_color $on_error;
@define-color error_color $error;
@define-color window_bg_color $surface_container;
@define-color window_fg_color $on_surface;
@define-color view_bg_color $surface;
@define-color view_fg_color $on_surface;
@define-color headerbar_bg_color $surface_container_high;
@define-color headerbar_fg_color $on_surface;
@define-color headerbar_border_color $outline_variant;
@define-color headerbar_backdrop_color $surface_container;
@define-color sidebar_bg_color $surface_container_high;
@define-color sidebar_fg_color $on_surface;
@define-color sidebar_backdrop_color $surface_container;
@define-color secondary_sidebar_bg_color $surface_container;
@define-color secondary_sidebar_fg_color $on_surface;
@define-color secondary_sidebar_backdrop_color $surface_container_low;
@define-color card_bg_color $surface_container_high;
@define-color card_fg_color $on_surface;
@define-color dialog_bg_color $surface_container_highest;
@define-color dialog_fg_color $on_surface;
@define-color popover_bg_color $surface_container_highest;
@define-color popover_fg_color $on_surface;
@define-color thumbnail_bg_color $surface_container_highest;
@define-color thumbnail_fg_color $on_surface;
@define-color theme_bg_color $surface_container;
@define-color theme_fg_color $on_surface;
@define-color theme_base_color $surface;
@define-color theme_text_color $on_surface;
@define-color theme_selected_bg_color $primary;
@define-color theme_selected_fg_color $on_primary;
@define-color theme_unfocused_bg_color $surface_container;
@define-color theme_unfocused_fg_color $on_surface_variant;
@define-color theme_unfocused_base_color $surface;
@define-color theme_unfocused_text_color $on_surface;
@define-color theme_unfocused_selected_bg_color $primary;
@define-color theme_unfocused_selected_fg_color $on_primary;
@define-color insensitive_bg_color $surface_container_low;
@define-color insensitive_fg_color $outline;
@define-color insensitive_base_color $surface;
@define-color unfocused_insensitive_color $outline;
@define-color borders $outline_variant;
@define-color unfocused_borders $outline_variant;"

root4=":root {
  --accent-blue: $primary;
  --accent-bg-color: $primary;
  --accent-fg-color: $on_primary;
  --accent-color: $accent;
  --window-bg-color: $surface_container;
  --window-fg-color: $on_surface;
  --view-bg-color: $surface;
  --view-fg-color: $on_surface;
  --headerbar-bg-color: $surface_container_high;
  --headerbar-fg-color: $on_surface;
  --sidebar-bg-color: $surface_container_high;
  --sidebar-fg-color: $on_surface;
  --secondary-sidebar-bg-color: $surface_container;
  --secondary-sidebar-fg-color: $on_surface;
  --card-bg-color: $surface_container_high;
  --card-fg-color: $on_surface;
  --dialog-bg-color: $surface_container_highest;
  --dialog-fg-color: $on_surface;
  --popover-bg-color: $surface_container_highest;
  --popover-fg-color: $on_surface;
}"

printf '/* Generated by kde-material-you-gtk. Do not edit. */\n%s\n' \
  "$defs" > "$gtk3/material-you-plasma.css"
printf '/* Generated by kde-material-you-gtk. Do not edit. */\n%s\n%s\n' \
  "$defs" "$root4" > "$gtk4/material-you-plasma.css"

for dir in "$gtk3" "$gtk4"; do
  wildos-gtk-session-css plasma "$dir"
done

# O plugin gtkconfig do KDE reescreve colors.css logo depois de trocar
# o esquema de cores, e o colorreload-gtk-module do GTK3 só recarrega
# colors.css ao vivo. Espera a reescrita e anexa a paleta atual ali
# tambem, para apps GTK3 ja abertos atualizarem sem reiniciar.
gtk3_changed=false
for _ in {1..20}; do
  new_mtime3="$(stat -c %y "$gtk3/colors.css" 2>/dev/null || true)"
  if [ -n "$new_mtime3" ] && [ "$new_mtime3" != "$old_mtime3" ]; then
    gtk3_changed=true
    break
  fi
  sleep 0.05
done

glass3_css="$(cat @WILDOS_GLASS@/share/wildos-glass/gtk3.css)"
glass4_css="$(cat @WILDOS_GLASS@/share/wildos-glass/gtk4.css)"

block3="/* kde-material-you-gtk:start */
$defs
$glass3_css"

block4="/* kde-material-you-gtk:start */
$defs
$root4
$glass4_css"

apply_colors_css() {
  local file="$1"
  local body="$2"
  local tmp
  tmp="${file}.kmy.$$"
  if [ -f "$file" ]; then
    awk '/^\/\* kde-material-you-gtk:start \*\/$/{exit} {print}' "$file" > "$tmp"
  else
    : > "$tmp"
  fi
  if [ -s "$tmp" ] && [ -n "$(tail -c 1 "$tmp")" ]; then
    printf '\n' >> "$tmp"
  fi
  printf '%s\n' "$body" >> "$tmp"
  mv -f "$tmp" "$file"
}

apply_colors_css "$gtk3/colors.css" "$block3"

if [ "$gtk3_changed" = true ]; then
  for _ in {1..10}; do
    new_mtime4="$(stat -c %y "$gtk4/colors.css" 2>/dev/null || true)"
    if [ -n "$new_mtime4" ] && [ "$new_mtime4" != "$old_mtime4" ]; then
      break
    fi
    sleep 0.05
  done
fi
apply_colors_css "$gtk4/colors.css" "$block4"

# Tema do kitty seguindo a mesma paleta (sempre o esquema dark,
# igual ao GTK).
kitty="$config_dir/kitty"
mkdir -p "$kitty"
cat > "$kitty/material-you-KDE.conf" <<EOF
# Generated by kde-material-you-gtk. Do not edit.
foreground ${on_surface}
background ${surface}
cursor ${primary}
cursor_text_color ${on_primary}
selection_background ${primary}
selection_foreground ${on_primary}
url_color ${accent}
active_border_color ${primary}
inactive_border_color ${outline_variant}
active_tab_background ${primary}
active_tab_foreground ${on_primary}
inactive_tab_background ${surface_container}
inactive_tab_foreground ${on_surface_variant}
tab_bar_background ${surface_container_low}
mark1_foreground ${error}
mark1_background ${surface_container_highest}
mark2_foreground ${primary}
mark2_background ${surface_container_highest}
mark3_foreground ${accent}
mark3_background ${surface_container_highest}
# ANSI: o "verde" (color2) segue o accent do sistema.
color0 ${surface_container_highest}
color1 ${error}
color2 ${primary}
color3 ${tertiary}
color4 ${secondary}
color5 ${primary_fixed}
color6 ${on_primary_container}
color7 ${on_surface_variant}
color8 ${outline}
color9 ${on_error_container}
color10 ${primary_fixed}
color11 ${tertiary_container}
color12 ${secondary_fixed}
color13 ${on_tertiary_container}
color14 ${on_secondary_container}
color15 ${on_surface}
EOF

# Recarrega a config dos kitty abertos (SIGUSR1).
pkill -USR1 -x kitty 2>/dev/null || true
