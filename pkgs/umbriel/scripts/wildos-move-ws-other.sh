# Move a janela em foco para a workspace N (1..5) do outro monitor.
idx="${1:-}"
[[ "$idx" =~ ^[1-5]$ ]] || exit 2

outputs_json="$(umbriel outputs --json)"
cur="$(jq -r '([.[] | select(.focused)][0].name // empty)' <<< "$outputs_json")"
other="$(jq -r --arg cur "$cur" '[.[] | select(.name != $cur)][0].name // empty' <<< "$outputs_json")"
if [[ -n "$other" ]]; then
  exec umbriel msg window-move-to-workspace --index "$idx" --output "$other"
else
  exec umbriel msg window-move-to-workspace --index "$idx"
fi
