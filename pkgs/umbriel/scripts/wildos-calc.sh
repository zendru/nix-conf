# Calculadora rápida no Rofi (com tema pywal) que copia o resultado.
exec wildos-rofi -show calc -modi calc -no-show-match -no-sort \
  -p "Calculadora" \
  -calc-command "printf '%s' '{result}' | wl-copy"
