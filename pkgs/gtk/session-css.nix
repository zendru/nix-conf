{
  writeShellApplication,
  coreutils,
  gawk,
}:

writeShellApplication {
  name = "wildos-gtk-session-css";
  runtimeInputs = [
    coreutils
    gawk
  ];
  text = ''
    umask 077
    session=$1
    dir=$2
    mkdir -p "$dir"
    css="$dir/gtk.css"
    tmp="$(mktemp "$dir/.gtk.css.XXXXXX")"
    trap 'rm -f "$tmp"' EXIT

    printf '/* Wild OS GTK: %s */\n' "$session" > "$tmp"
    if [ "$session" = plasma ] && [ -r "$dir/colors.css" ]; then
      printf "@import 'colors.css';\n" >> "$tmp"
    fi
    if [ -r "$dir/material-you-$session.css" ]; then
      printf "@import 'material-you-%s.css';\n" "$session" >> "$tmp"
      if [ -r "$dir/wildos-glass.css" ]; then
        printf "@import 'wildos-glass.css';\n" >> "$tmp"
      fi
    fi

    # GTK only loads one user gtk.css. Keep other user CSS after our imports.
    if [ -f "$css" ]; then
      awk "
        /^[[:space:]]*@import ['\"](colors|material-you(-umbriel|-plasma)?|wildos-glass)\\.css['\"];[[:space:]]*$/ { next }
        /^\\/\\* Wild OS GTK: (umbriel|plasma) \\*\\/$/ { next }
        { print }
      " "$css" >> "$tmp"
    fi

    if ! cmp -s "$tmp" "$css"; then
      chmod 644 "$tmp"
      mv -f "$tmp" "$css"
    fi

    # O módulo de recarga do KDE lê colors.css diretamente, mesmo sem
    # @import. Só deixe esse módulo ativo no GTK3 do Plasma.
    settings="$dir/settings.ini"
    if [ "''${dir##*/}" = gtk-3.0 ] && [ -f "$settings" ]; then
      awk -v session="$session" '
        /^gtk-modules=/ {
          count = split(substr($0, length("gtk-modules=") + 1), modules, ":")
          value = ""
          for (i = 1; i <= count; i++) {
            if (modules[i] != "" && modules[i] != "colorreload-gtk-module")
              value = value (value == "" ? "" : ":") modules[i]
          }
          if (session == "plasma")
            value = value (value == "" ? "" : ":") "colorreload-gtk-module"
          if (value != "")
            print "gtk-modules=" value
          found = 1
          next
        }
        { print }
        END {
          if (!found && session == "plasma")
            print "gtk-modules=colorreload-gtk-module"
        }
      ' "$settings" > "$tmp"
      if ! cmp -s "$tmp" "$settings"; then
        chmod --reference="$settings" "$tmp"
        mv -f "$tmp" "$settings"
      fi
    fi
  '';
}
