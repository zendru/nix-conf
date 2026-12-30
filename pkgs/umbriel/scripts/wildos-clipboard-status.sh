types="$(timeout 1 wl-paste --list-types 2>/dev/null || true)"
class="has-clip"
case "$types" in
  "") tooltip="Clipboard vazio — clique para abrir o histórico"; class="empty" ;;
  *x-kde-passwordManagerHint*|*x-kde-secret*) tooltip="Conteúdo protegido" ;;
  *image/*) tooltip="Imagem copiada" ;;
  *text/uri-list*) tooltip="Arquivo ou endereço copiado" ;;
  *text/plain*|*UTF8_STRING*)
    tooltip="$(timeout 1 wl-paste --type text --no-newline 2>/dev/null | head -c 180 || true)"
    tooltip="${tooltip:-Texto copiado}"
    ;;
  *) tooltip="Conteúdo copiado" ;;
esac
jq -cn --arg tooltip "$tooltip" --arg class "$class" \
  '{text:"󰅌", tooltip:($tooltip | @html), class:$class}'
