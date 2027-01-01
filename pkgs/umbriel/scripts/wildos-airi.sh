# Só as janelas interativas principais: Settings fica livre no monitor atual.
action="${1:-toggle}"

OUTPUT="${WILDOS_AIRI_OUTPUT:-}"
MARGIN=20
GAP=16

all_windows() {
  umbriel windows --json | jq -c 'if type == "array" then . else .windows end'
}

airi_stage_windows() {
  all_windows | jq -c '
    map(select(.app_id == "ai-moeru-airi" and (.title == "AIRI" or .title == "Chat")))'
}

airi_all_closeable() {
  all_windows | jq -c '
    map(select(.app_id == "ai-moeru-airi" and
      (.title == "AIRI" or .title == "Chat" or .title == "Settings")))'
}

# Mantém AIRI, Chat e Inlay alinhados no workspace ativo do monitor esquerdo.
# Settings não é movida: abre e permanece no monitor onde o usuário está.
layout_windows() {
  local all windows previous
  local ws_json target_output target_ws target_index
  local id output workspace
  local main_id main_w chat_id inlay_id

  all="$(all_windows)"
  windows="$(airi_stage_windows | jq -c 'map(select((.minimized // false) != true))')"
  if [[ "$(jq 'length' <<< "$windows")" -eq 0 ]]; then
    return 0
  fi
  previous="$(jq -r 'map(select(.focused))[0].id // empty' <<< "$all")"

  ws_json="$(umbriel workspaces --json)"
  target_output="$OUTPUT"
  if [[ -z "$target_output" ]]; then
    target_output="$(umbriel outputs --json | jq -r '([.[] | select(.focused)][0].name // .[0].name // empty)')"
  fi
  target_ws="$(jq -r --arg out "$target_output" \
    '[.[] | select(.output == $out and .active == true)][0].id // empty' <<< "$ws_json")"
  if [[ -z "$target_ws" ]]; then
    target_output="$(umbriel outputs --json | jq -r \
      '([.[] | select(.focused)][0].name // .[0].name // empty)')"
    target_ws="$(jq -r --arg out "$target_output" \
      '[.[] | select(.output == $out and .active == true)][0].id //
       [.[] | select(.output == $out)][0].id // empty' <<< "$ws_json")"
  fi
  [[ -n "$target_output" && -n "$target_ws" ]] || return 0
  target_index="$(jq -r --arg id "$target_ws" \
    '[.[] | select(.id == $id)][0].index // empty' <<< "$ws_json")"
  [[ -n "$target_index" ]] || return 0

  while IFS=$'\t' read -r id output workspace; do
    [[ -n "$id" ]] || continue
    if [[ "$output" != "$target_output" || "$workspace" != "$target_ws" ]]; then
      umbriel msg window-focus "$id" >/dev/null 2>&1 || continue
      umbriel msg window-move-to-workspace --index "$target_index" \
        --output "$target_output" >/dev/null 2>&1 || true
    fi
  done < <(jq -r '.[] | [.id, .output, .workspace] | @tsv' <<< "$windows")

  windows="$(airi_stage_windows | jq -c 'map(select((.minimized // false) != true))')"
  main_id="$(jq -r 'map(select(.title == "AIRI"))[0].id // empty' <<< "$windows")"
  main_w="$(jq -r 'map(select(.title == "AIRI"))[0].w // 420' <<< "$windows")"
  chat_id="$(jq -r 'map(select(.title == "Chat"))[0].id // empty' <<< "$windows")"

  if [[ -n "$main_id" ]]; then
    umbriel msg window-move-to bottom_right "$MARGIN" "$MARGIN" --window "$main_id" \
      >/dev/null 2>&1 || true
  fi
  if [[ -n "$chat_id" ]]; then
    umbriel msg window-move-to bottom_right "$((MARGIN + GAP + main_w))" "$MARGIN" \
      --window "$chat_id" >/dev/null 2>&1 || true
  fi

  # A Inlay é um overlay click-through: só realinha se estiver visível.
  windows="$(all_windows | jq -c '
    map(select(.app_id == "ai-moeru-airi" and .title == "Inlay" and .visible == true))')"
  inlay_id="$(jq -r '.[0].id // empty' <<< "$windows")"
  if [[ -n "$inlay_id" ]]; then
    output="$(jq -r '.[0].output // empty' <<< "$windows")"
    workspace="$(jq -r '.[0].workspace // empty' <<< "$windows")"
    if [[ "$output" != "$target_output" || "$workspace" != "$target_ws" ]]; then
      umbriel msg window-focus "$inlay_id" >/dev/null 2>&1 || true
      umbriel msg window-move-to-workspace --index "$target_index" \
        --output "$target_output" >/dev/null 2>&1 || true
    fi
    umbriel msg window-move-to bottom 0 104 --window "$inlay_id" >/dev/null 2>&1 || true
  fi

  if [[ -n "$previous" ]] && all_windows | jq -e --arg id "$previous" 'any(.[]; .id == $id)' >/dev/null; then
    umbriel msg window-focus "$previous" >/dev/null 2>&1 || true
  fi
}

warmup_ai() {
  # Pré-carrega Visão (Qwen3-VL) e Ouvido (Whisper large-v3-turbo) na RX 5500 XT
  # em segundo plano para eliminar o delay na primeira fala/captura de tela.
  curl -sf -m 2 -X POST http://127.0.0.1:17865/warmup >/dev/null 2>&1 &
  curl -sf -m 2 -X POST http://127.0.0.1:17864/warmup >/dev/null 2>&1 &
}

unload_ai() {
  # Libera 100% da VRAM da RX 5500 XT quando a AIRI for encerrada.
  curl -sf -m 3 -X POST http://127.0.0.1:17865/unload >/dev/null 2>&1 &
  curl -sf -m 3 -X POST http://127.0.0.1:17864/unload >/dev/null 2>&1 &
}

launch_airi() {
  warmup_ai
  airi --ozone-platform-hint=auto "$@" &
  local airi_pid=$!
  (
    for _ in {1..120}; do
      sleep 0.25
      [[ "$(jq 'length' <<< "$(airi_stage_windows)")" -gt 0 ]] || continue
      sleep 0.4
      layout_windows
      break
    done
  ) &
  wait "$airi_pid"
  unload_ai
}

windows="$(airi_stage_windows)"
main="$(jq -r 'map(select(.title=="AIRI"))[0].id // empty' <<< "$windows")"
chat="$(jq -r 'map(select(.title=="Chat"))[0].id // empty' <<< "$windows")"

case "$action" in
  close)
    closeables="$(airi_all_closeable)"
    mapfile -t ids < <(jq -r 'sort_by(.title=="AIRI")[] | .id' <<< "$closeables")
    for id in "${ids[@]}"; do
      umbriel msg window-close "$id" >/dev/null 2>&1 || true
    done
    unload_ai
    exit 0 ;;
  layout)
    layout_windows
    exit 0 ;;
  move-monitor)
    current_out="$(jq -r '(map(select(.title == "AIRI"))[0].output // .[0].output // empty)' <<< "$windows")"
    if [[ -n "$current_out" ]]; then
      other_out="$(umbriel outputs --json | jq -r --arg cur "$current_out" \
        '[.[] | select(.name != $cur)][0].name // empty')"
      if [[ -n "$other_out" ]]; then
        OUTPUT="$other_out"
      fi
    fi
    layout_windows
    exit 0 ;;
  toggle)
    if [[ -z "$main" && -z "$chat" ]]; then
      launch_airi --wildos-chat
      exit 0
    fi
    # Se qualquer uma das duas (personagem ou chat) estiver visível, minimiza ambas.
    # Caso contrário, traz as duas juntas (e abre o chat se ainda não existir).
    if jq -e 'any(.[]; .visible == true and ((.minimized // false) != true))' <<< "$windows" >/dev/null; then
      [[ -n "$chat" ]] && umbriel msg window-minimize "$chat" >/dev/null 2>&1 || true
      [[ -n "$main" ]] && umbriel msg window-minimize "$main" >/dev/null 2>&1 || true
    else
      warmup_ai
      [[ -n "$main" ]] && umbriel msg window-focus "$main" >/dev/null 2>&1 || true
      if [[ -n "$chat" ]]; then
        umbriel msg window-focus "$chat" >/dev/null 2>&1 || true
        layout_windows
      else
        launch_airi --wildos-chat
      fi
    fi
    exit 0 ;;
  chat|avatar)
    target="$chat"
    if [[ "$action" == avatar ]]; then target="$main"; fi
    if [[ -z "$target" ]]; then
      if [[ "$action" == avatar ]]; then
        launch_airi
      else
        launch_airi --wildos-chat
      fi
      exit 0
    fi
    if jq -e --arg id "$target" \
      'any(.[]; .id == $id and .visible == true and ((.minimized // false) != true))' \
      <<< "$windows" >/dev/null; then
      umbriel msg window-minimize "$target"
    else
      umbriel msg window-focus "$target"
    fi
    layout_windows
    exit 0 ;;
  *) echo 'uso: wildos-airi {toggle|chat|avatar|layout|move-monitor|close}' >&2; exit 2 ;;
esac
