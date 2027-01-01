cache_dir="${XDG_CACHE_HOME:-$HOME/.cache}/wildos"
usage_cache="$cache_dir/agy-usage.cache"

refresh_usage() {
  local raw
  mkdir -p "$cache_dir"
  if raw="$(timeout 10 agy usage 2>/dev/null | awk -F'\t' '$1=="Gemini Models" || $1=="Claude and GPT models"')" && [ -n "$raw" ]; then
    printf '%s\n' "$raw" > "$usage_cache.tmp"
    mv -f "$usage_cache.tmp" "$usage_cache"
  fi
}

if [ "${1:-}" = "menu" ]; then
  choice="$(printf '%s\n' \
    "󰚩  Abrir Antigravity Web" \
    "󰅩  Abrir OpenCode Desktop" \
    "󰖟  Abrir OpenCode Web" \
    "󰓅  Atualizar cota do Antigravity" |
    wildos-rofi -dmenu -i -p "Central de IA")" || exit 0
  case "$choice" in
    *Antigravity*Web*) exec wildos-detach antigravity-web antigravity-web-open ;;
    *"OpenCode Desktop"*) exec wildos-detach opencode opencode-desktop ;;
    *"OpenCode Web"*) exec wildos-detach opencode-web xdg-open http://127.0.0.1:4096 ;;
    *Atualizar*) refresh_usage ;;
  esac
  exit 0
fi

# 1. OpenCode status
oc_ok=0
oc_state="offline"
oc_class="offline"
oc_model="OpenCode"
oc_tip="OpenCode: offline"
oc_updated=0

if sessions="$(timeout 4 opencode api get '/api/session?parentID=null&archived=false&limit=20&order=desc' 2>/dev/null)" &&
   active="$(timeout 4 opencode api get /api/session/active 2>/dev/null)"; then
  oc_ok=1
  eval "$(jq -nr --argjson sessions "$sessions" --argjson active "$active" '
    ($sessions.data | sort_by(.time.updated) | reverse) as $recent |
    ([$recent[] | select($active.data[.id] != null)][0] // $recent[0]) as $s |
    if $s == null then
      "oc_state=\"pronta\"\noc_class=\"idle\"\noc_model=\"OpenCode\"\noc_updated=0\noc_tip=\"OpenCode: nenhuma sessão recente\""
    else
      (if $active.data[$s.id] then ["trabalhando", "running"]
       elif $s.outcome == "succeeded" then ["concluído", "done"]
       elif $s.outcome == "failed" then ["falhou", "failed"]
       elif $s.outcome == "interrupted" then ["interrompido", "idle"]
       else ["em espera", "idle"] end) as $st |
      ($s.model.id // "OpenCode" | split("/") | last | sub("^gpt-"; "GPT-")
        | sub("-astra$"; " Astra") | sub("-codex$"; " Codex")
        | if length > 19 then .[:18] + "…" else . end) as $m |
      ([
        "OpenCode · \($st[0])",
        "  Sessão: \($s.title // "Sem título")",
        "  Modelo: \([$s.model.providerID, ($s.model.id // "?"), $s.model.variant] | map(select(. != null and . != "")) | join(" · "))",
        "  Tokens: \($s.tokens.input // 0) in / \($s.tokens.output // 0) out (US$ \((($s.cost // 0) * 100 | round) / 100))"
      ] | join("\n")) as $tip |
      "oc_state=\($st[0] | @sh)\noc_class=\($st[1] | @sh)\noc_model=\($m | @sh)\noc_updated=\($s.time.updated // 0)\noc_tip=\($tip | @sh)"
    end' 2>/dev/null || true)"
fi

# 2. Antigravity status
ag_active=0
ag_state="offline"
ag_class="offline"
ag_title=""
ag_updated=0
ag_tip="Antigravity: offline"

if systemctl --user is-active --quiet antigravity-web.service 2>/dev/null; then
  ag_state="pronta"
  ag_class="idle"
  ag_tip="Antigravity · pronto (http://localhost:4400)"

  if agy_out="$(timeout 4 agy conversations list 2>/dev/null)"; then
    ag_line="$(printf '%s\n' "$agy_out" | awk '
      /^[0-9a-f]{8}-[0-9a-f]{4}-/ {
        id=$1; dt=""; st=""; title="";
        for (i=2; i<=NF; i++) {
          if ($i ~ /^[0-9]{4}-[0-9]{2}-[0-9]{2}$/) {
            dt=$i " " $(i+1);
            st=$(i+2);
            for (j=i+3; j<=NF; j++) title = title (title=="" ? "" : " ") $j;
            break;
          }
        }
        print dt "|" st "|" title;
      }' | sort -r | head -n 1)"

    if [ -n "$ag_line" ]; then
      ag_dt="${ag_line%%|*}"
      rest="${ag_line#*|}"
      ag_st="${rest%%|*}"
      ag_title="${rest#*|}"
      ag_updated="$(date -d "$ag_dt" +%s 2>/dev/null || echo 0)"
      ag_updated=$((ag_updated * 1000))
      case "$ag_st" in
        running|working|busy|active)
          ag_active=1
          ag_state="trabalhando"
          ag_class="running"
          ;;
        failed|error)
          ag_state="falhou"
          ag_class="failed"
          ;;
        *)
          ag_state="pronta"
          ag_class="idle"
          ;;
      esac
      ag_tip="$(printf 'Antigravity · %s\n  Conversa: %s (%s)' "$ag_state" "${ag_title:-Sem título}" "$ag_dt")"
    fi
  fi
fi

# 2b. Antigravity quota (cacheado por 5 min para não pesar no poll da Waybar)
ag_quota_badge=""
ag_quota_tip=""
if [ "$ag_class" != "offline" ]; then
  now_ts="$(date +%s)"
  cache_mtime="$(stat -c %Y "$usage_cache" 2>/dev/null || echo 0)"
  if [ ! -s "$usage_cache" ] || [ $((now_ts - cache_mtime)) -ge 300 ]; then
    refresh_usage
  fi
  if [ -s "$usage_cache" ]; then
    g_week="$(awk -F'\t' '$1=="Gemini Models" && $2=="Weekly Limit Remaining" {print $3}' "$usage_cache" | head -n 1)"
    g_week_iso="$(awk -F'\t' '$1=="Gemini Models" && $2=="Weekly Limit Remaining" {print $4}' "$usage_cache" | head -n 1)"
    g_5h="$(awk -F'\t' '$1=="Gemini Models" && $2=="Five Hour Limit Remaining" {print $3}' "$usage_cache" | head -n 1)"
    g_5h_iso="$(awk -F'\t' '$1=="Gemini Models" && $2=="Five Hour Limit Remaining" {print $4}' "$usage_cache" | head -n 1)"
    c_week="$(awk -F'\t' '$1=="Claude and GPT models" && $2=="Weekly Limit Remaining" {print $3}' "$usage_cache" | head -n 1)"
    c_5h="$(awk -F'\t' '$1=="Claude and GPT models" && $2=="Five Hour Limit Remaining" {print $3}' "$usage_cache" | head -n 1)"

    g_5h_rst=""
    g_week_rst=""
    [ -n "$g_5h_iso" ] && g_5h_rst="$(date -d "$g_5h_iso" '+%H:%M' 2>/dev/null || printf '%s' "$g_5h_iso")"
    [ -n "$g_week_iso" ] && g_week_rst="$(date -d "$g_week_iso" '+%d/%m %H:%M' 2>/dev/null || printf '%s' "$g_week_iso")"

    if [ -n "$g_5h" ]; then
      ag_quota_badge=" · ${g_5h}"
    elif [ -n "$g_week" ]; then
      ag_quota_badge=" · ${g_week}"
    fi
    ag_quota_tip="$(printf '  Cota Gemini: %s (5h) · %s (sem.)' "${g_5h:-?}" "${g_week:-?}")"
    [ -n "$g_5h_rst" ] && ag_quota_tip+="$(printf '\n  Renova 5h: %s' "$g_5h_rst")"
    [ -n "$g_week_rst" ] && ag_quota_tip+="$(printf '\n  Renova sem.: %s' "$g_week_rst")"
    if [ -n "$c_5h" ] || [ -n "$c_week" ]; then
      ag_quota_tip+="$(printf '\n  Claude/GPT: %s (5h) · %s (sem.)' "${c_5h:-?}" "${c_week:-?}")"
    fi
    ag_tip+="$(printf '\n%s' "$ag_quota_tip")"
  fi
fi

# 3. Combine both into one unified pill
text="IA · offline"
cls="offline"

if [ "$oc_class" = "running" ] && [ "$ag_active" -eq 1 ]; then
  text="IA · OpenCode + Antigravity${ag_quota_badge}"
  cls="running"
elif [ "$ag_active" -eq 1 ]; then
  text="Antigravity · trabalhando${ag_quota_badge}"
  cls="running"
elif [ "$oc_class" = "running" ]; then
  text="${oc_model} · trabalhando${ag_quota_badge}"
  cls="running"
elif [ "$oc_ok" -eq 1 ] && [ "$ag_class" != "offline" ]; then
  if [ "$ag_updated" -gt "$oc_updated" ]; then
    text="Antigravity · ${ag_state}${ag_quota_badge}"
    cls="$ag_class"
  else
    text="${oc_model} · ${oc_state}${ag_quota_badge}"
    cls="$oc_class"
  fi
elif [ "$oc_ok" -eq 1 ]; then
  text="${oc_model} · ${oc_state}"
  cls="$oc_class"
elif [ "$ag_class" != "offline" ]; then
  text="Antigravity · ${ag_state}${ag_quota_badge}"
  cls="$ag_class"
fi

tooltip="$(printf '%s\n\n%s\n\nClique: abrir Central de IA' "$oc_tip" "$ag_tip")"
jq -nc --arg text "$text" --arg cls "$cls" --arg tip "$tooltip" \
  '{text:($text | @html), class:$cls, tooltip:($tip | @html)}'
