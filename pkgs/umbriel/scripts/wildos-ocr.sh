# OCR de região da tela (português + inglês) direto para o clipboard.
geometry="$(slurp)" || exit 0
[ -n "$geometry" ] || exit 0

text="$(grim -g "$geometry" - | tesseract stdin stdout -l por+eng --psm 6 2>/dev/null | sed -e 's/[[:space:]]*$//' || true)"
if [ -z "$text" ]; then
  notify-send -a "OCR" -u low -t 2500 -i "dialog-information" "Nenhum texto detectado" "Tente selecionar uma área maior ou mais nítida."
  exit 0
fi

printf '%s' "$text" | wl-copy
preview="$(printf '%s' "$text" | head -n 3 | tr '\n' ' ' | cut -c1-120)"
notify-send -a "OCR" -u low -t 3500 -i "edit-copy" "Texto copiado" "$preview"
