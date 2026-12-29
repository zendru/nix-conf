config_dir="${XDG_CONFIG_HOME:-$HOME/.config}"
state_dir="$config_dir/wildos"
mkdir -p "$state_dir"

force=0
wallpaper=""
if [ "${1:-}" = "--force" ]; then
  force=1
  wallpaper="${2:-}"
fi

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

rgba() {
  local hex="${1#\#}" alpha="$2" r g b
  r=$((16#${hex:0:2}))
  g=$((16#${hex:2:2}))
  b=$((16#${hex:4:2}))
  printf 'rgba(%d, %d, %d, %s)' "$r" "$g" "$b" "$alpha"
}

mix_hex() {
  local a="${1#\#}" b="${2#\#}" pct="$3"
  local ar=$((16#${a:0:2})) ag=$((16#${a:2:2})) ab=$((16#${a:4:2}))
  local br=$((16#${b:0:2})) bgc=$((16#${b:2:2})) bb=$((16#${b:4:2}))
  local r=$(((ar * (100 - pct) + br * pct) / 100))
  local g=$(((ag * (100 - pct) + bgc * pct) / 100))
  local bl=$(((ab * (100 - pct) + bb * pct) / 100))
  printf '#%02x%02x%02x' "$r" "$g" "$bl"
}

if [ -z "$wallpaper" ]; then
  wallpaper="$(current_wallpaper)"
fi

if [ -z "$wallpaper" ] || [ ! -r "$wallpaper" ]; then
  exit 0
fi

stamp="$wallpaper|$(stat -c %Y "$wallpaper" 2>/dev/null || echo 0)"
old_stamp="$(head -n 1 "$state_dir/theme.wallpaper" 2>/dev/null || true)"
colors_file="$HOME/.cache/wal/colors.json"

# Assinatura dos templates instalados: quando um rebuild atualiza os .in
# (CSS do Waybar/rofi/SwayNC), o boot regenera os arquivos do usuário mesmo
# que o wallpaper não tenha mudado.
templates_sig="$(
  for t in \
    /etc/xdg/wildos/waybar-style.css.in \
    /etc/xdg/wildos/rofi-wildos.rasi.in \
    /etc/xdg/wildos/swaync.css.in; do
    [ -r "$t" ] || continue
    printf '%s\0' "$t"
    cat "$t"
  done | sha256sum | cut -d' ' -f1
)"
old_templates_sig="$(head -n 1 "$state_dir/theme.templates" 2>/dev/null || true)"

# No boot (--ensure), se o wallpaper não mudou, os templates são os mesmos
# e os arquivos já existem, sai direto em vez de disparar dezenas de
# chamadas ao kwriteconfig6.
if [ "$force" = 0 ] && [ "$stamp" = "$old_stamp" ] \
  && [ "$templates_sig" = "$old_templates_sig" ] \
  && [ -r "$colors_file" ] && [ -r "$state_dir/waybar.css" ] \
  && [ -r "$state_dir/rofi.rasi" ] && [ -r "$state_dir/swaync.css" ] \
  && [ -r "$config_dir/umbriel/colors.toml" ] \
  && [ -r "$config_dir/gtk-3.0/material-you.css" ] \
  && [ -r "$config_dir/gtk-4.0/material-you.css" ] \
  && [ -r "$HOME/.local/share/icons/WildOS-Breeze/.wildos-accent" ] \
  && [ -r "$HOME/.local/share/icons/WildOS-Breeze/index.theme" ]; then
  exit 0
fi

if [ "$force" = 1 ] || [ "$stamp" != "$old_stamp" ] || [ ! -r "$colors_file" ] || [ ! -r "$state_dir/waybar.css" ]; then
  wal -i "$wallpaper" -n -q -s -t -e >/dev/null 2>&1 || true
  printf '%s\n' "$stamp" > "$state_dir/theme.wallpaper"
fi

if [ ! -r "$colors_file" ]; then
  exit 0
fi

IFS=$'\t' read -r c_bg c_fg c_cursor c0 c1 c2 c3 c4 c5 c6 c7 c8 c9 c10 c11 c12 c13 c14 c15 < <(
  jq -r '[
    .special.background,
    .special.foreground,
    .special.cursor,
    .colors.color0,
    .colors.color1,
    .colors.color2,
    .colors.color3,
    .colors.color4,
    .colors.color5,
    .colors.color6,
    .colors.color7,
    .colors.color8,
    .colors.color9,
    .colors.color10,
    .colors.color11,
    .colors.color12,
    .colors.color13,
    .colors.color14,
    .colors.color15
  ] | @tsv' "$colors_file"
)

if [ -z "${c_bg:-}" ] || [ -z "${c_fg:-}" ] || [ -z "${c4:-}" ]; then
  exit 0
fi

bg="$c_bg"
fg="$c_fg"
cursor="$c_cursor"
bg_alt="$c0"
accent="$c4"
urgent="$c1"
green="$c2"
yellow="$c3"
blue="$c4"
purple="$c5"
cyan="$c6"
white="$c7"
dim="$c8"

bg_trans="$(rgba "$bg" 0.88)"
bg_alt_trans="$(rgba "$bg_alt" 0.96)"
module_bg="$(rgba "$bg_alt" 0.72)"
accent_fg="$bg"
accent_trans="$(rgba "$accent" 0.18)"
accent_soft="$(rgba "$accent" 0.16)"
accent_border="$(rgba "$accent" 0.35)"
accent_border_soft="$(rgba "$accent" 0.16)"
urgent_trans="$(rgba "$urgent" 0.22)"
green_trans="$(rgba "$green" 0.18)"
border="$(rgba "$dim" 0.55)"
card_bg="$(rgba "$fg" 0.07)"
card_hover="$(rgba "$fg" 0.12)"
fg_muted="$(rgba "$fg" 0.72)"

render() {
  local template="$1" output="$2" content
  [ -r "$template" ] || return 0
  content="$(cat "$template")"
  content="${content//@BG_TRANS@/$bg_trans}"
  content="${content//@BG_ALT_TRANS@/$bg_alt_trans}"
  content="${content//@BG_HOVER@/$bg_alt}"
  content="${content//@MODULE_BG@/$module_bg}"
  content="${content//@FG_DIM@/$dim}"
  content="${content//@ACCENT_FG@/$accent_fg}"
  content="${content//@ACCENT_TRANS@/$accent_trans}"
  content="${content//@ACCENT_SOFT@/$accent_soft}"
  content="${content//@ACCENT_BORDER_SOFT@/$accent_border_soft}"
  content="${content//@ACCENT_BORDER@/$accent_border}"
  content="${content//@URGENT_TRANS@/$urgent_trans}"
  content="${content//@GREEN_TRANS@/$green_trans}"
  content="${content//@CARD_BG@/$card_bg}"
  content="${content//@CARD_HOVER@/$card_hover}"
  content="${content//@FG_MUTED@/$fg_muted}"
  content="${content//@ACCENT@/$accent}"
  content="${content//@URGENT@/$urgent}"
  content="${content//@GREEN@/$green}"
  content="${content//@YELLOW@/$yellow}"
  content="${content//@MEM@/$blue}"
  content="${content//@PURPLE@/$purple}"
  content="${content//@CYAN@/$cyan}"
  content="${content//@WHITE@/$white}"
  content="${content//@MUTED@/$dim}"
  content="${content//@BORDER@/$border}"
  content="${content//@FG@/$fg}"
  content="${content//@BG@/$bg}"
  printf '%s\n' "$content" > "$output.tmp"
  mv "$output.tmp" "$output"
  chmod 644 "$output"
}

render /etc/xdg/wildos/waybar-style.css.in "$state_dir/waybar.css"
render /etc/xdg/wildos/rofi-wildos.rasi.in "$state_dir/rofi.rasi"
render /etc/xdg/wildos/swaync.css.in "$state_dir/swaync.css"
printf '%s\n' "$templates_sig" > "$state_dir/theme.templates"
chmod 644 "$state_dir/theme.templates"

write_gtk_colors() {
  local dir="$1" file="$config_dir/gtk-$1/material-you.css"
  mkdir -p "$config_dir/gtk-$dir"
  {
    printf '/* Generated by wildos-theme (pywal). Do not edit. */\n'
    cat <<EOF
@define-color accent_bg_color $accent;
@define-color accent_fg_color $accent_fg;
@define-color accent_color $accent;
@define-color destructive_bg_color $urgent;
@define-color destructive_fg_color $accent_fg;
@define-color destructive_color $urgent;
@define-color error_bg_color $urgent;
@define-color error_fg_color $accent_fg;
@define-color error_color $urgent;
@define-color window_bg_color $bg_alt;
@define-color window_fg_color $fg;
@define-color view_bg_color $bg;
@define-color view_fg_color $fg;
@define-color headerbar_bg_color $bg_alt;
@define-color headerbar_fg_color $fg;
@define-color headerbar_border_color $dim;
@define-color headerbar_backdrop_color $bg_alt;
@define-color sidebar_bg_color $bg_alt;
@define-color sidebar_fg_color $fg;
@define-color sidebar_backdrop_color $bg_alt;
@define-color secondary_sidebar_bg_color $bg;
@define-color secondary_sidebar_fg_color $fg;
@define-color secondary_sidebar_backdrop_color $bg;
@define-color card_bg_color $bg_alt;
@define-color card_fg_color $fg;
@define-color dialog_bg_color $bg_alt;
@define-color dialog_fg_color $fg;
@define-color popover_bg_color $bg_alt;
@define-color popover_fg_color $fg;
@define-color thumbnail_bg_color $bg_alt;
@define-color thumbnail_fg_color $fg;
@define-color theme_bg_color $bg_alt;
@define-color theme_fg_color $fg;
@define-color theme_base_color $bg;
@define-color theme_text_color $fg;
@define-color theme_selected_bg_color $accent;
@define-color theme_selected_fg_color $accent_fg;
@define-color theme_unfocused_bg_color $bg_alt;
@define-color theme_unfocused_fg_color $dim;
@define-color theme_unfocused_base_color $bg;
@define-color theme_unfocused_text_color $fg;
@define-color theme_unfocused_selected_bg_color $accent;
@define-color theme_unfocused_selected_fg_color $accent_fg;
@define-color insensitive_bg_color $bg_alt;
@define-color insensitive_fg_color $dim;
@define-color insensitive_base_color $bg;
@define-color unfocused_insensitive_color $dim;
@define-color borders $dim;
@define-color unfocused_borders $dim;
EOF
    if [ "$dir" = "4.0" ]; then
      cat <<EOF
:root {
  --accent-blue: $accent;
  --accent-bg-color: $accent;
  --accent-fg-color: $accent_fg;
  --accent-color: $accent;
  --window-bg-color: $bg_alt;
  --window-fg-color: $fg;
  --view-bg-color: $bg;
  --view-fg-color: $fg;
  --headerbar-bg-color: $bg_alt;
  --headerbar-fg-color: $fg;
  --sidebar-bg-color: $bg_alt;
  --sidebar-fg-color: $fg;
  --secondary-sidebar-bg-color: $bg;
  --secondary-sidebar-fg-color: $fg;
  --card-bg-color: $bg_alt;
  --card-fg-color: $fg;
  --dialog-bg-color: $bg_alt;
  --dialog-fg-color: $fg;
  --popover-bg-color: $bg_alt;
  --popover-fg-color: $fg;
}
EOF
    fi
  } > "$file"
  chmod 644 "$file"
}

write_gtk_colors "3.0"
write_gtk_colors "4.0"

# Breeze recolorido com o accent do pywal. O KIconLoader do KDE já troca as
# classes ColorScheme-* nos apps KDE, mas GTK/Electron leem o SVG direto;
# esta variante sobrescreve os ícones com ColorScheme-Accent e herda o resto
# do breeze-dark.
write_breeze_icons() {
  local src="/run/current-system/sw/share/icons/breeze-dark"
  [ -d "$src" ] || return 0
  local theme_dir="$HOME/.local/share/icons/WildOS-Breeze"
  local stamp="$theme_dir/.wildos-accent"
  if [ -r "$stamp" ] && [ "$(cat "$stamp" 2>/dev/null || true)" = "$accent" ] && [ -f "$theme_dir/index.theme" ]; then
    return 0
  fi

  # Monta num diretório temporário e só troca no fim: se algo falhar, o tema
  # antigo continua inteiro em vez de ficar pela metade.
  local tmp_dir="$theme_dir.tmp.$$"
  local list
  list="$(mktemp)"
  rm -rf "$tmp_dir"
  if ! mkdir -p "$tmp_dir"; then
    rm -f "$list"
    return 0
  fi
  if ! sed -E \
    -e 's/^Name=.*/Name=Wild OS Breeze/' \
    -e '/^Name\[/d' \
    -e 's/^Inherits=.*/Inherits=breeze-dark,hicolor/' \
    "$src/index.theme" > "$tmp_dir/index.theme"; then
    rm -rf "$tmp_dir"
    rm -f "$list"
    return 0
  fi
  if ! grep -q '^Inherits=' "$tmp_dir/index.theme"; then
    sed -i '/^\[Icon Theme\]/a Inherits=breeze-dark,hicolor' "$tmp_dir/index.theme"
  fi

  # 5.323 SVGs contêm ColorScheme-Accent; rodar um sed/mkdir por arquivo em
  # série levava ~18 s. Em paralelo (xargs -P) cai para ~4 s. Os caminhos da
  # lista são relativos à pasta de ícones, então o xargs roda com cwd nela.
  (
    cd "$src" 2>/dev/null || exit 0
    grep -RlZ --include='*.svg' 'ColorScheme-Accent' . 2>/dev/null || true
  ) > "$list"

  # shellcheck disable=SC2016
  (
    cd "$src" 2>/dev/null || exit 0
    xargs -0 -r -P "$(nproc)" -n 80 bash -c '
      theme_dir="$1"
      accent="$2"
      shift 2
      for rel in "$@"; do
        dest="$theme_dir/${rel#./}"
        mkdir -p "$(dirname "$dest")" || continue
        if sed "s/#3daee9/$accent/Ig" "$rel" > "$dest.tmp" 2>/dev/null; then
          mv -f "$dest.tmp" "$dest" || rm -f "$dest.tmp"
        else
          rm -f "$dest.tmp"
        fi
      done
    ' bash "$tmp_dir" "$accent" < "$list" || true
  )
  rm -f "$list"

  printf '%s\n' "$accent" > "$tmp_dir/.wildos-accent"
  chmod 644 "$tmp_dir/.wildos-accent" "$tmp_dir/index.theme" 2>/dev/null || true
  rm -rf "$theme_dir"
  mv "$tmp_dir" "$theme_dir"
}

write_breeze_icons

# Kitty: o kitty.conf do usuário inclui material-you.conf.
kitty_conf="$config_dir/kitty/material-you.conf"
mkdir -p "$config_dir/kitty"
cat > "$kitty_conf" <<EOF
# Generated by wildos-theme (pywal). Do not edit.
foreground $fg
background $bg
cursor $cursor
cursor_text_color $accent_fg
selection_background $accent
selection_foreground $accent_fg
url_color $accent
active_border_color $accent
inactive_border_color $dim
active_tab_background $accent
active_tab_foreground $accent_fg
inactive_tab_background $bg_alt
inactive_tab_foreground $dim
tab_bar_background $bg
mark1_foreground $urgent
mark1_background $bg_alt
mark2_foreground $accent
mark2_background $bg_alt
mark3_foreground $cyan
mark3_background $bg_alt
color0 $c0
color1 $c1
color2 $c2
color3 $c3
color4 $c4
color5 $c5
color6 $c6
color7 $c7
color8 $c8
color9 $c9
color10 $c10
color11 $c11
color12 $c12
color13 $c13
color14 $c14
color15 $c15
EOF
chmod 644 "$kitty_conf"
if pgrep -x kitty >/dev/null 2>&1; then
  pkill -USR1 -x kitty 2>/dev/null || true
fi

# Qt5/Qt6 (qt5ct/qt6ct): paleta customizada com o accent do pywal.
write_qt_config() {
  local qt="$1"
  local base="$config_dir/$qt"
  local scheme="$base/colors/pywal.conf"
  local conf="$base/$qt.conf"
  local active disabled icon_theme

  mkdir -p "$base/colors"
  active="$fg, $bg_alt, $dim, $dim, $bg, $dim, $fg, $fg, $fg, $bg, $bg_alt, $dim, $accent, $accent_fg, $cyan, $purple, $bg_alt, $bg_alt, $fg, $dim"
  disabled="$dim, $bg_alt, $dim, $dim, $bg, $dim, $dim, $dim, $dim, $bg, $bg_alt, $dim, $accent, $bg, $dim, $dim, $bg_alt, $bg_alt, $dim, $dim"
  cat > "$scheme" <<EOF
[ColorScheme]
active_colors=$active
disabled_colors=$disabled
inactive_colors=$active
EOF
  chmod 644 "$scheme"

  if [ ! -f "$conf" ]; then
    icon_theme="$(sed -n 's/^gtk-icon-theme-name=//p' "$config_dir/gtk-3.0/settings.ini" 2>/dev/null | head -n 1)"
    [ -n "$icon_theme" ] || icon_theme="breeze-dark"
    cat > "$conf" <<EOF
[Appearance]
color_scheme_path=$scheme
custom_palette=true
icon_theme=$icon_theme
standard_dialogs=default
style=Fusion
EOF
  fi
  if command -v kwriteconfig6 >/dev/null 2>&1; then
    kwriteconfig6 --file "$conf" --group Appearance --key custom_palette true >/dev/null 2>&1 || true
    kwriteconfig6 --file "$conf" --group Appearance --key color_scheme_path "$scheme" >/dev/null 2>&1 || true
  fi
}

write_qt_config "qt5ct"
write_qt_config "qt6ct"

# KDE/Qt com platform theme "kde" (Dolphin, Ark, etc.) leem as cores de
# ~/.config/kdeglobals e de um esquema .colors. Mantemos o mesmo esquema
# pywal (só as cores; ícones/estilo/comportamento do kdeglobals ficam).
write_kde_colors() {
  command -v kwriteconfig6 >/dev/null 2>&1 || return 0
  local kdeglobals="$config_dir/kdeglobals"
  local scheme_dir="$HOME/.local/share/color-schemes"
  local scheme="$scheme_dir/WildOSPywal.colors"
  local kde_bg="$bg"
  local kde_bg_alt kde_hover
  kde_bg_alt="$(mix_hex "$bg" "$fg" 8)"
  kde_hover="$(mix_hex "$accent" "$fg" 22)"
  mkdir -p "$scheme_dir"

  cat > "$scheme" <<EOF
[ColorEffects:Disabled]
Color=$kde_bg_alt
ColorAmount=0.5
ColorEffect=3
ContrastAmount=0
ContrastEffect=0
IntensityAmount=0
IntensityEffect=0

[ColorEffects:Inactive]
ChangeSelectionColor=true
Color=#000000
ColorAmount=0.025
ColorEffect=0
ContrastAmount=0.1
ContrastEffect=0
Enable=true
IntensityAmount=0
IntensityEffect=0

[Colors:Button]
BackgroundAlternate=$kde_bg
BackgroundNormal=$kde_bg_alt
DecorationFocus=$accent
DecorationHover=$kde_hover
ForegroundActive=$fg
ForegroundInactive=$dim
ForegroundLink=$accent
ForegroundNegative=$urgent
ForegroundNeutral=$yellow
ForegroundNormal=$fg
ForegroundPositive=$green
ForegroundVisited=$purple

[Colors:Complementary]
BackgroundAlternate=$kde_bg_alt
BackgroundNormal=$kde_bg
DecorationFocus=$accent
DecorationHover=$kde_hover
ForegroundActive=$fg
ForegroundInactive=$dim
ForegroundLink=$accent
ForegroundNegative=$urgent
ForegroundNeutral=$yellow
ForegroundNormal=$fg
ForegroundPositive=$green
ForegroundVisited=$purple

[Colors:Header]
BackgroundAlternate=$kde_bg
BackgroundNormal=$kde_bg_alt
DecorationFocus=$accent
DecorationHover=$kde_hover
ForegroundActive=$fg
ForegroundInactive=$dim
ForegroundLink=$accent
ForegroundNegative=$urgent
ForegroundNeutral=$yellow
ForegroundNormal=$fg
ForegroundPositive=$green
ForegroundVisited=$purple

[Colors:Header][Inactive]
BackgroundAlternate=$kde_bg_alt
BackgroundNormal=$kde_bg
DecorationFocus=$accent
DecorationHover=$kde_hover
ForegroundActive=$dim
ForegroundInactive=$dim
ForegroundLink=$accent
ForegroundNegative=$urgent
ForegroundNeutral=$yellow
ForegroundNormal=$dim
ForegroundPositive=$green
ForegroundVisited=$purple

[Colors:Selection]
BackgroundAlternate=$accent
BackgroundNormal=$accent
DecorationFocus=$accent
DecorationHover=$kde_hover
ForegroundActive=$accent_fg
ForegroundInactive=$accent_fg
ForegroundLink=$accent_fg
ForegroundNegative=$accent_fg
ForegroundNeutral=$accent_fg
ForegroundNormal=$accent_fg
ForegroundPositive=$accent_fg
ForegroundVisited=$accent_fg

[Colors:Tooltip]
BackgroundAlternate=$kde_bg
BackgroundNormal=$kde_bg_alt
DecorationFocus=$accent
DecorationHover=$kde_hover
ForegroundActive=$fg
ForegroundInactive=$dim
ForegroundLink=$accent
ForegroundNegative=$urgent
ForegroundNeutral=$yellow
ForegroundNormal=$fg
ForegroundPositive=$green
ForegroundVisited=$purple

[Colors:View]
BackgroundAlternate=$kde_bg_alt
BackgroundNormal=$kde_bg
DecorationFocus=$accent
DecorationHover=$kde_hover
ForegroundActive=$fg
ForegroundInactive=$dim
ForegroundLink=$accent
ForegroundNegative=$urgent
ForegroundNeutral=$yellow
ForegroundNormal=$fg
ForegroundPositive=$green
ForegroundVisited=$purple

[Colors:Window]
BackgroundAlternate=$kde_bg_alt
BackgroundNormal=$kde_bg
DecorationFocus=$accent
DecorationHover=$kde_hover
ForegroundActive=$fg
ForegroundInactive=$dim
ForegroundLink=$accent
ForegroundNegative=$urgent
ForegroundNeutral=$yellow
ForegroundNormal=$fg
ForegroundPositive=$green
ForegroundVisited=$purple

[General]
ColorScheme=WildOSPywal
Name=Wild OS Pywal
shadeSortColumn=true

[KDE]
contrast=4
frameContrast=0.2
EOF
  chmod 644 "$scheme"

  kde_set() {
    kwriteconfig6 --file "$kdeglobals" --group "$1" --key "$2" "$3" >/dev/null 2>&1 || true
  }
  kde_group() {
    local group="$1" bg_n="$2" bg_a="$3" fg_n="$4" fg_in="$5"
    kde_set "$group" BackgroundNormal "$bg_n"
    kde_set "$group" BackgroundAlternate "$bg_a"
    kde_set "$group" DecorationFocus "$accent"
    kde_set "$group" DecorationHover "$kde_hover"
    kde_set "$group" ForegroundActive "$fg_n"
    kde_set "$group" ForegroundInactive "$fg_in"
    kde_set "$group" ForegroundLink "$accent"
    kde_set "$group" ForegroundNegative "$urgent"
    kde_set "$group" ForegroundNeutral "$yellow"
    kde_set "$group" ForegroundNormal "$fg_n"
    kde_set "$group" ForegroundPositive "$green"
    kde_set "$group" ForegroundVisited "$purple"
  }

  kde_group "Colors:Window" "$kde_bg" "$kde_bg_alt" "$fg" "$dim"
  kde_group "Colors:View" "$kde_bg" "$kde_bg_alt" "$fg" "$dim"
  kde_group "Colors:Button" "$kde_bg_alt" "$kde_bg" "$fg" "$dim"
  kde_group "Colors:Tooltip" "$kde_bg_alt" "$kde_bg" "$fg" "$dim"
  kde_group "Colors:Complementary" "$kde_bg" "$kde_bg_alt" "$fg" "$dim"
  kde_group "Colors:Header" "$kde_bg_alt" "$kde_bg" "$fg" "$dim"
  kde_group "Colors:Selection" "$accent" "$accent" "$accent_fg" "$accent_fg"
  kde_set "ColorEffects:Disabled" Color "$kde_bg_alt"

  kwriteconfig6 --file "$kdeglobals" --group "Colors:Header" --group "Inactive" \
    --key BackgroundNormal "$kde_bg" >/dev/null 2>&1 || true
  kwriteconfig6 --file "$kdeglobals" --group "Colors:Header" --group "Inactive" \
    --key BackgroundAlternate "$kde_bg_alt" >/dev/null 2>&1 || true
  kwriteconfig6 --file "$kdeglobals" --group "Colors:Header" --group "Inactive" \
    --key ForegroundNormal "$dim" >/dev/null 2>&1 || true
  kwriteconfig6 --file "$kdeglobals" --group "Colors:Header" --group "Inactive" \
    --key ForegroundInactive "$dim" >/dev/null 2>&1 || true
  kwriteconfig6 --file "$kdeglobals" --group "Colors:Header" --group "Inactive" \
    --key DecorationFocus "$accent" >/dev/null 2>&1 || true
  kwriteconfig6 --file "$kdeglobals" --group "Colors:Header" --group "Inactive" \
    --key DecorationHover "$kde_hover" >/dev/null 2>&1 || true

  kwriteconfig6 --file "$kdeglobals" --group General --key ColorSchemeHash \
    --delete >/dev/null 2>&1 || true
  kwriteconfig6 --file "$kdeglobals" --group General --key ColorScheme \
    WildOSPywal --notify >/dev/null 2>&1 || true
}

write_kde_colors

# Cores do próprio Umbriel (bordas, painéis, overview) — incluídas pelo
# config principal via [include.optional]; o Umbriel recarrega ao mudar.
umbriel_dir="$config_dir/umbriel"
mkdir -p "$umbriel_dir"
cat > "$umbriel_dir/colors.toml" <<EOF
[colors]
background = "${bg}FF"
text_primary = "${fg}FF"
text_muted = "${dim}FF"
accent_primary = "${accent}FF"
accent_secondary = "${cyan}FF"
warning = "${yellow}FF"
error = "${urgent}FF"
insert_hint = "${accent}80"
backdrop = "${bg}FF"
shadow = "#0000007F"

[colors.border]
focused = "${accent}FF"
unfocused = "${dim}FF"
outer = "${bg}FF"

[colors.overview]
background_tint = "${bg}B0"
workspace_background = "#00000044"
badge = "${accent}FF"
EOF
chmod 644 "$umbriel_dir/colors.toml"

# No boot só gera os arquivos; evita corrida com o autostart (dois waybars).
# Em troca de wallpaper (--force), aí sim recarrega barra e notificações.
if [ "$force" = 1 ]; then
  if pgrep -x '.waybar-wrapped' >/dev/null 2>&1; then
    # SIGUSR2 recarrega o CSS sem matar o processo; reiniciar a Waybar
    # derruba o StatusNotifierHost e ícones de bandeja (SNI) somem.
    pkill -USR2 -x '.waybar-wrapped' 2>/dev/null || true
  else
    (wildos-waybar >/dev/null 2>&1 &)
  fi
  if pgrep -f 'swaync -c /etc/xdg/wildos/swaync-config.json' >/dev/null 2>&1; then
    swaync-client -rs >/dev/null 2>&1 || true
  fi
  # O backend GTK do portal carrega o CSS do tema uma vez no start; sem
  # reiniciar, diálogos de arquivo de apps Electron/Chrome ficam com as
  # cores antigas do wallpaper anterior.
  if systemctl --user is-active --quiet xdg-desktop-portal-gtk.service 2>/dev/null; then
    systemctl --user restart xdg-desktop-portal-gtk.service >/dev/null 2>&1 || true
  fi
fi
