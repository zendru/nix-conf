# Usa a API local do OpenCode, sem ler mensagens nem abrir o banco de dados.
unavailable() {
  jq -nc '{text:"IA · offline", class:"offline", tooltip:"OpenCode indisponível."}'
}

if ! sessions="$(timeout 5 opencode api get '/api/session?parentID=null&archived=false&limit=20&order=desc')" ||
   ! active="$(timeout 5 opencode api get /api/session/active)"; then
  unavailable
  exit 0
fi

jq -nc --argjson sessions "$sessions" --argjson active "$active" '
  ($sessions.data | sort_by(.time.updated) | reverse) as $recent |
  ([$recent[] | select($active.data[.id] != null)][0] // $recent[0]) as $s |
  if $s == null then
    {text:"IA · pronta", class:"idle", tooltip:"Nenhuma sessão recente."}
  else
    (if $active.data[$s.id] then ["trabalhando", "running"]
     elif $s.outcome == "succeeded" then ["concluído", "done"]
     elif $s.outcome == "failed" then ["falhou", "failed"]
     elif $s.outcome == "interrupted" then ["interrompido", "idle"]
     else ["em espera", "idle"] end) as $state |
    ($s.model.id // "IA" | split("/") | last | sub("^gpt-"; "GPT-")
      | sub("-astra$"; " Astra") | sub("-codex$"; " Codex")
      | if length > 21 then .[:20] + "…" else . end) as $model |
    {text:("\($model) · \($state[0])" | @html), class:$state[1],
     tooltip:([($s.title // "OpenCode"),
       ([$s.model.providerID, ($s.model.id // "Modelo não informado"), $s.model.variant]
         | map(select(. != null and . != "")) | join(" · ")),
       "Entrada: \($s.tokens.input // 0) tokens",
       "Saída: \($s.tokens.output // 0) tokens",
       "Custo estimado da sessão: US$ \((($s.cost // 0) * 100 | round) / 100)"] | join("\n") | @html)}
  end' || unavailable
