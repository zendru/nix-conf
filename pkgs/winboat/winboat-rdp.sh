# Abre apps do Windows do WinBoat como janelas nativas do KDE usando o
# cliente wildos-rdp (RemoteApp/RAIL), sem o daemon/shell do Wild OS.
# A porta RDP (faixa 47300-47309, escolhida a cada início do container) e
# as credenciais são lidas do próprio WinBoat em ~/.winboat, então nada
# secreto fica neste repositório.

CONFIG="${WINBOAT_CONFIG:-$HOME/.winboat/winboat.config.json}"
COMPOSE="${WINBOAT_COMPOSE:-$HOME/.winboat/docker-compose.yml}"
CONTAINER="${WINBOAT_CONTAINER:-WinBoat}"
RDP_CLIENT="${WILDOS_RDP:-@RDP@}"
PICKER="${WINBOAT_RDP_PICKER:-@PICKER@}"
STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/winboat-rdp"
LOG="$STATE_DIR/wildos-rdp.log"
DATA_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/winboat-rdp"
ICON_DIR="$DATA_DIR/icons"
SHORTCUT_DIR="$DATA_DIR/shortcuts"
mkdir -p "$STATE_DIR"

notify() {
  local title="$1" body="$2"
  if command -v notify-send >/dev/null 2>&1; then
    notify-send -a WinBoat -i winboat "$title" "$body" 2>/dev/null || true
  fi
  printf 'winboat-rdp: %s: %s\n' "$title" "$body" >&2
}
die() { notify "WinBoat" "$1"; exit 1; }

# Remove quebras de linha/controles e vírgulas: o /app do FreeRDP separa
# campos por vírgula e cada argumento chega por uma linha no stdin.
plain() { printf '%s' "$1" | tr ',\000-\037\177' ' '; }

compose_value() {
  [[ -r "$COMPOSE" ]] || return 0
  sed -n "s/^[[:space:]]*$1:[[:space:]]*//p" "$COMPOSE" | head -n1 | sed 's/^"//; s/"$//'
}

container_running() {
  [[ "$(docker inspect -f '{{.State.Running}}' "$CONTAINER" 2>/dev/null || true)" == "true" ]]
}

rdp_port() {
  docker port "$CONTAINER" 3389/tcp 2>/dev/null | awk -F: 'NR == 1 { print $NF }'
}

guest_port() {
  docker port "$CONTAINER" 7148/tcp 2>/dev/null | awk -F: 'NR == 1 { print $NF }'
}

# Connection Request X.224 mínimo e espera o Connection Confirm: a porta do
# docker-proxy aceita conexão antes de o Windows subir, então só assim dá
# para saber que o serviço RDP está realmente respondendo.
rdp_ready() {
  local port="$1" reply
  # shellcheck disable=SC2016 # expansões são do bash interno, com o $1 em '_'
  reply=$(timeout 3 bash -c '
    exec 3<>/dev/tcp/127.0.0.1/"$1" || exit 1
    printf "\x03\x00\x00\x13\x0e\xe0\x00\x00\x00\x00\x00\x01\x00\x08\x00\x03\x00\x00\x00" >&3
    head -c 11 <&3 | od -An -tx1 | tr -d " \n"
  ' _ "$port" 2>/dev/null) || return 1
  [[ ${reply:0:2} == "03" && ${reply:10:2} == "d0" ]]
}

wait_for_rdp() {
  local timeout_s="${WINBOAT_RDP_WAIT:-240}" deadline port
  deadline=$((SECONDS + timeout_s))
  while (( SECONDS < deadline )); do
    if container_running; then
      port=$(rdp_port)
      if [[ -n $port ]] && rdp_ready "$port"; then
        printf '%s\n' "$port"
        return 0
      fi
    fi
    sleep 1
  done
  return 1
}

# Mesma escala que o agente do Wild OS usa: a escala do Xwayland no kwinrc.
display_scale_percent() {
  local cfg="${XDG_CONFIG_HOME:-$HOME/.config}/kwinrc" scale=""
  if [[ -r $cfg ]]; then
    scale=$(awk -F= '
      /^\[/ { xwayland = ($0 == "[Xwayland]"); next }
      xwayland && $1 == "Scale" { print $2; exit }
    ' "$cfg")
  fi
  awk -v s="${scale:-1}" 'BEGIN {
    p = int(s * 100 + 0.5)
    if (p < 100) p = 100
    if (p > 500) p = 500
    print p
  }'
}

list_apps() {
  if [[ -r "$CONFIG" ]]; then
    jq -r '(.customApps // [])[] | "\(.Name)\t\(.Path)"' "$CONFIG" 2>/dev/null || true
  fi
}

custom_entry() {
  local key="$1"
  [[ -r "$CONFIG" ]] || return 1
  jq -r --arg key "$key" '
    (.customApps // [])
    | map(select((.Name // "") | ascii_downcase == ($key | ascii_downcase)))
    | .[0] // empty
    | "\(.Name)\t\(.Path)"
  ' "$CONFIG" 2>/dev/null | head -n1
}

custom_apps_json() {
  if [[ -r "$CONFIG" ]]; then
    jq -c '
      [(.customApps // [])[] | {
        Name: (.Name // ""),
        Path: (.Path // ""),
        Args: (.Args // ""),
        Source: "custom",
        Icon: (.Icon // "")
      }]
    ' "$CONFIG" 2>/dev/null || printf '[]'
  else
    printf '[]'
  fi
}

# Apps customizadas não têm o ícone extraído no WinBoat (o config guarda um
# placeholder). Pede ao guest server o ícone real do .exe (/get-icon, que usa
# ExtractAssociatedIcon no Windows); se falhar, mantém o ícone do config.
enrich_custom_icons() {
  local port="$1" custom="$2" count i item path icon fetched result="[]"
  count=$(jq 'length' <<<"$custom")
  for ((i = 0; i < count; i++)); do
    item=$(jq -c --argjson i "$i" '.[$i]' <<<"$custom")
    path=$(jq -r '.Path // ""' <<<"$item")
    icon=$(jq -r '.Icon // ""' <<<"$item")
    if [[ -n $path && -n $port ]]; then
      if fetched=$(curl -fsS --max-time 10 -X POST "http://127.0.0.1:$port/get-icon" \
          --data-urlencode "path=$path" 2>/dev/null) \
        && [[ $fetched == iVBORw0KGgo* ]]; then
        icon=$(printf '%s' "$fetched" | tr -d '\r\n')
      fi
    fi
    item=$(jq -c --arg icon "$icon" '.Icon = $icon' <<<"$item")
    result=$(printf '%s\n%s\n' "$result" "$item" | jq -s '.[0] + [.[1]]')
  done
  printf '%s' "$result"
}

# Todos os apps do Windows: os que o guest server do WinBoat descobre (o
# mesmo /apps que a janela do WinBoat usa, com nome, caminho e ícone) mais os
# customApps do winboat.config.json, que o guest server não conhece.
windows_apps_json() {
  local timeout_s="${1:-${WINBOAT_RDP_WAIT:-240}}" allow_start="${2:-1}"
  local port="" deadline raw="" custom="" req_timeout
  if ! container_running; then
    if [[ $allow_start != 1 ]]; then
      return 1
    fi
    notify "WinBoat" "Iniciando o Windows… isso pode levar um minuto."
    docker start "$CONTAINER" >/dev/null 2>&1 || return 1
  fi
  deadline=$((SECONDS + timeout_s))
  req_timeout=$(( timeout_s < 20 ? timeout_s : 20 ))
  while (( SECONDS < deadline )); do
    port=$(guest_port)
    if [[ -n $port ]]; then
      if raw=$(curl -fsS --max-time "$req_timeout" "http://127.0.0.1:$port/apps" 2>/dev/null) \
        && jq -e 'type == "array"' >/dev/null 2>&1 <<<"$raw"; then
        break
      fi
    fi
    raw=""
    sleep 1
  done
  if [[ -z $raw ]]; then
    if [[ $allow_start == 1 ]]; then
      notify "WinBoat" "O guest server do WinBoat não respondeu com a lista de apps."
    fi
    return 1
  fi
  custom=$(custom_apps_json)
  if [[ -n $custom && $custom != '[]' ]]; then
    custom=$(enrich_custom_icons "$port" "$custom")
  fi
  printf '%s\n%s\n' "$raw" "$custom" | jq -s '
    (.[0] + .[1])
    | map(select((.Name // "") != "" and (.Path // "") != ""))
    | unique_by((.Path // "") | ascii_downcase)
    | sort_by((.Name // "") | ascii_downcase)
  '
}

desktop_dir() {
  local file dir
  if [[ -n ${WINBOAT_RDP_DESKTOP_DIR:-} ]]; then
    printf '%s\n' "$WINBOAT_RDP_DESKTOP_DIR"
    return 0
  fi
  file="${XDG_CONFIG_HOME:-$HOME/.config}/user-dirs.dirs"
  if [[ -r $file ]]; then
    # shellcheck disable=SC2016 # \$HOME é literal no arquivo user-dirs.dirs
    dir=$(sed -n 's/^XDG_DESKTOP_DIR="\$HOME\(.*\)"$/\1/p' "$file" | head -n1)
    if [[ -n $dir ]]; then
      printf '%s\n' "$HOME$dir"
      return 0
    fi
  fi
  printf '%s\n' "$HOME/Desktop"
}

make_slug() {
  local name="$1" path="$2" base hash
  base=$(printf '%s' "$name" | tr '[:upper:]' '[:lower:]' \
    | sed 's/[^a-z0-9]\+/-/g; s/^-//; s/-$//' | cut -c1-40)
  [[ -n $base ]] || base="app"
  hash=$(printf '%s' "$path" | md5sum | cut -c1-6)
  printf '%s-%s\n' "$base" "$hash"
}

# Cria o atalho na área de trabalho (~/Área de trabalho) e no menu do KDE.
# O .desktop chama "winboat-rdp --shortcut-launch ID", que lê o caminho do
# registro em ~/.local/share/winboat-rdp/shortcuts/ID.json; assim nenhum
# caminho do Windows com barras invertidas vai parar no campo Exec.
create_shortcut() {
  local name="$1" path="$2" args="${3:-}" icon_b64="${4:-}"
  local slug clean_name escaped_name icon_path icon_field meta content desktop menu file_name
  [[ -n $name && -n $path ]] || die "Nome ou caminho do app vazio."
  clean_name=$(printf '%s' "$name" | tr '\r\n' '  ')
  escaped_name=$(printf '%s' "$clean_name" | sed 's/\\/\\\\/g')
  slug=$(make_slug "$clean_name" "$path")
  mkdir -p "$ICON_DIR" "$SHORTCUT_DIR"
  icon_field="winboat"
  if [[ -n $icon_b64 ]]; then
    icon_path="$ICON_DIR/$slug.png"
    if printf '%s' "$icon_b64" | base64 -d > "$icon_path" 2>/dev/null && [[ -s $icon_path ]]; then
      icon_field="$icon_path"
    else
      rm -f "$icon_path"
    fi
  fi
  meta="$SHORTCUT_DIR/$slug.json"
  jq -n --arg id "$slug" --arg name "$clean_name" --arg path "$path" --arg args "$args" \
    '{id: $id, name: $name, path: $path, args: $args}' > "$meta"
  content=$(printf '%s\n' \
    '[Desktop Entry]' \
    'Type=Application' \
    'Version=1.0' \
    "Name=$escaped_name" \
    'Comment=App do Windows via WinBoat (Wild OS RemoteApp)' \
    "Exec=winboat-rdp --shortcut-launch $slug" \
    "Icon=$icon_field" \
    'Terminal=false' \
    'Categories=Utility;' \
    'StartupNotify=false' \
    'X-WinBoat-Shortcut=true')
  desktop=$(desktop_dir)
  menu="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
  mkdir -p "$desktop" "$menu"
  file_name="${clean_name//\//-} (Windows).desktop"
  printf '%s\n' "$content" > "$desktop/$file_name"
  chmod +x "$desktop/$file_name"
  printf '%s\n' "$content" > "$menu/winboat-rdp-$slug.desktop"
  chmod +x "$menu/winboat-rdp-$slug.desktop"
  notify "WinBoat" "Atalho criado: $clean_name (área de trabalho e menu do KDE)"
  printf '%s\n' "$desktop/$file_name"
}

remove_shortcut() {
  local name="$1" path="$2" clean_name slug meta menu desktop
  clean_name=$(printf '%s' "$name" | tr '\r\n' '  ')
  slug=$(make_slug "$clean_name" "$path")
  meta="$SHORTCUT_DIR/$slug.json"
  menu="${XDG_DATA_HOME:-$HOME/.local/share}/applications/winboat-rdp-$slug.desktop"
  desktop="$(desktop_dir)/${clean_name//\//-} (Windows).desktop"
  rm -f "$meta" "$ICON_DIR/$slug.png" "$menu" "$desktop"
  notify "WinBoat" "Atalho removido: $clean_name"
}

# Converte o catálogo (Name/Path/Args/Icon) em itens do seletor gráfico,
# marcando em shortcutId os apps que já têm atalho criado.
apps_items_json() {
  local catalog="$1" existing='[]' f meta
  if [[ -d $SHORTCUT_DIR ]]; then
    for f in "$SHORTCUT_DIR"/*.json; do
      [[ -e $f ]] || continue
      meta=$(jq -c '{id: .id, path: .path}' "$f" 2>/dev/null || true)
      [[ -n $meta ]] || continue
      existing=$(printf '%s\n%s\n' "$existing" "$meta" | jq -s '.[0] + [.[1]]')
    done
  fi
  printf '%s\n%s\n' "$catalog" "$existing" | jq -s '
    .[0] as $apps | .[1] as $existing
    | $apps | map(. as $app | {
        name: ($app.Name // ""),
        path: ($app.Path // ""),
        args: ($app.Args // ""),
        icon: ($app.Icon // ""),
        iconName: "winboat",
        kind: "program",
        shortcutId: ([$existing[] | select((.path // "") == ($app.Path // "")) | .id][0] // "")
      })
  '
}

picker_choose() {
  local title="$1" items="$2" select="${3:-}"
  local -a args=(--title "$title")
  [[ -n $select ]] && args+=(--select "$select")
  [[ -x $PICKER ]] || die "Seletor não encontrado: $PICKER"
  printf '%s' "$items" | "$PICKER" "${args[@]}"
}

cmd_apps() {
  local catalog
  if ! catalog=$(windows_apps_json); then
    exit 1
  fi
  jq -r '.[] | "\(.Name)\t\(.Path)"' <<<"$catalog"
}

cmd_picker() {
  run_picker apps "Abrir no Windows"
}

# Laço do seletor: abre, executa a ação (abrir, criar atalho, remover
# atalho) e reabre quando criou/removeu atalho, mantendo o app selecionado.
run_picker() {
  local mode="$1" title="$2" catalog apps items head='[]' tail='[]'
  local guest_ok=0 result verb idx selected kind special path app_name args icon p select=""

  if [[ $mode == menu ]]; then
    if container_running && catalog=$(windows_apps_json 5 0) \
      && jq -e 'length > 0' >/dev/null 2>&1 <<<"$catalog"; then
      guest_ok=1
    else
      catalog=$(custom_apps_json)
    fi
    if [[ $guest_ok == 1 ]]; then
      head='[{"name":"Área de trabalho do Windows","icon":"","iconName":"computer","kind":"action","action":"desktop"}]'
      tail='[{"name":"Outro programa...","icon":"","iconName":"system-run","kind":"action","action":"other"}]'
    else
      head='[{"name":"Área de trabalho do Windows","icon":"","iconName":"computer","kind":"action","action":"desktop"},{"name":"Bloco de Notas","icon":"","iconName":"accessories-text-editor","kind":"action","action":"notepad"},{"name":"App instalado no Windows...","icon":"","iconName":"preferences-system-windows","kind":"action","action":"picker"}]'
      tail='[{"name":"Outro programa...","icon":"","iconName":"system-run","kind":"action","action":"other"}]'
    fi
  else
    if ! catalog=$(windows_apps_json); then
      exit 1
    fi
    if ! jq -e 'length > 0' >/dev/null <<<"$catalog"; then
      die "Nenhum app do Windows encontrado."
    fi
  fi

  while true; do
    apps=$(apps_items_json "$catalog")
    if [[ $mode == menu ]]; then
      items=$(printf '%s\n%s\n%s\n' "$head" "$apps" "$tail" | jq -s '.[0] + .[1] + .[2]')
    else
      items=$apps
    fi
    result=$(picker_choose "$title" "$items" "$select") || exit 0
    verb=${result%% *}
    idx=${result#* }
    [[ $idx =~ ^[0-9]+$ ]] || exit 0
    select=$idx
    selected=$(jq -c --argjson i "$idx" '.[$i]' <<<"$items")
    kind=$(jq -r '.kind // ""' <<<"$selected")
    app_name=$(jq -r '.name // ""' <<<"$selected")
    path=$(jq -r '.path // ""' <<<"$selected")
    args=$(jq -r '.args // ""' <<<"$selected")
    icon=$(jq -r '.icon // ""' <<<"$selected")

    if [[ $verb == shortcut && $kind == program ]]; then
      create_shortcut "$app_name" "$path" "$args" "$icon" >/dev/null
      continue
    fi
    if [[ $verb == remove && $kind == program ]]; then
      remove_shortcut "$app_name" "$path"
      continue
    fi
    if [[ $verb != open ]]; then
      exit 0
    fi
    if [[ $kind == program ]]; then
      exec "$0" --program "$path" "$app_name"
    fi
    special=$(jq -r '.action // ""' <<<"$selected")
    case "$special" in
      desktop) exec "$0" --desktop ;;
      notepad) exec "$0" --program notepad.exe "Bloco de Notas" ;;
      picker) exec "$0" --picker ;;
      other)
        p=$(kdialog --title "WinBoat" --inputbox "Caminho do programa no Windows:") || exit 0
        [[ -n $p ]] || exit 0
        exec "$0" --program "$p"
        ;;
      *) exit 0 ;;
    esac
  done
}

cmd_shortcut() {
  local query="${1:-}" catalog selected name path args icon
  if [[ -z $query ]]; then
    run_picker apps "Criar atalho na área de trabalho"
    return 0
  fi
  if ! catalog=$(windows_apps_json); then
    exit 1
  fi
  if ! jq -e 'length > 0' >/dev/null <<<"$catalog"; then
    die "Nenhum app do Windows encontrado."
  fi
  selected=$(jq -c --arg q "$query" '
    ($q | ascii_downcase) as $ql
    | (map(select((.Name // "") | ascii_downcase == $ql)) | .[0])
      // (map(select((.Name // "") | ascii_downcase | contains($ql))) | .[0])
      // empty
  ' <<<"$catalog")
  [[ -n $selected ]] || die "App '$query' não encontrado no Windows. Use --apps para listar."
  name=$(jq -r '.Name // ""' <<<"$selected")
  path=$(jq -r '.Path // ""' <<<"$selected")
  args=$(jq -r '.Args // ""' <<<"$selected")
  icon=$(jq -r '.Icon // ""' <<<"$selected")
  create_shortcut "$name" "$path" "$args" "$icon"
}

show_menu() {
  run_picker menu "Apps do Windows (WinBoat)"
}

usage() {
  cat <<'EOF'
Uso: winboat-rdp [opção | app]

Sem argumentos abre um menu com os apps do WinBoat, os apps instalados no
Windows (descobertos pelo guest server do WinBoat), o Bloco de Notas e a
área de trabalho inteira do Windows.

  --desktop             área de trabalho inteira do Windows em uma janela
  --list                lista os apps personalizados do WinBoat
  --custom NOME         abre um app personalizado do WinBoat pelo nome
  --program CAMINHO [TÍTULO]
                        abre um programa do Windows pelo caminho/.exe
  --apps                lista os apps instalados no Windows
  --picker              escolhe um app instalado no Windows e abre
  --shortcut [NOME]     cria atalho na área de trabalho e no menu do KDE
                        (sem NOME, mostra a lista de apps instalados)
  --shortcut-path NOME CAMINHO
                        cria atalho para um .exe fora da lista de apps
  NOME                  atalho para --custom NOME (ou caminho/.exe)

Variáveis: WINBOAT_CONTAINER, WINBOAT_COMPOSE, WINBOAT_USER,
WINBOAT_PASSWORD, WINBOAT_CONFIG, WINBOAT_RDP_WAIT (segundos, padrão 240),
WINBOAT_RDP_DESKTOP_DIR, WILDOS_RDP (caminho do cliente).
EOF
}

open_connection() {
  local desktop="$1" port
  local -a client_args=()
  if [[ $desktop == 1 ]]; then
    client_args=(--desktop)
  else
    client_args=(--title "$safe_title" --icon "$icon" --program "$safe_program" --exit-when-idle)
  fi

  set +e
  (
    if ! container_running; then
      notify "WinBoat" "Iniciando o Windows… isso pode levar um minuto."
      docker start "$CONTAINER" >/dev/null || exit 1
    fi
    if ! port=$(wait_for_rdp); then
      notify "WinBoat" "O Windows não respondeu na porta RDP a tempo."
      exit 1
    fi
    if [[ $desktop == 1 ]]; then
      printf '%s\n' \
        "/v:127.0.0.1:$port" \
        "/u:$(plain "$user")" \
        "/cert:tofu" \
        "/sec:nla" \
        "/auth-pkg-list:!kerberos" \
        "/title:$safe_title" \
        "/dynamic-resolution" \
        "+clipboard" \
        "/sound:sys:pulse" \
        "/scale-desktop:$scale_percent" \
        "/log-level:WARN" \
        "/p:$password"
    else
      printf '%s\n' \
        "/v:127.0.0.1:$port" \
        "/u:$(plain "$user")" \
        "/cert:tofu" \
        "/sec:nla" \
        "/auth-pkg-list:!kerberos" \
        "/app:program:$safe_program,name:$safe_title" \
        "+clipboard" \
        "+auto-reconnect" \
        "/sound:sys:pulse" \
        "/scale-desktop:$scale_percent" \
        "/log-level:WARN" \
        "/p:$password"
    fi
  ) | "$RDP_CLIENT" "${client_args[@]}" /args-from:stdin 2>&1 | tee "$LOG"
  local -a st=("${PIPESTATUS[@]}")
  set -e
  local rdp_status=${st[1]}

  if [[ $rdp_status -ne 0 ]]; then
    if grep -q 'refused the account\|LOGON_FAILURE\|AUTHENTICATION_FAILED' "$LOG" 2>/dev/null; then
      notify "WinBoat" "O Windows recusou o usuário/senha do WinBoat. Confira ~/.winboat/docker-compose.yml."
    else
      notify "WinBoat" "A conexão com o Windows terminou com erro (ou outra janela assumiu a sessão). Detalhes em $LOG."
    fi
  fi
  return "$rdp_status"
}

mode=""
custom=""
program=""
title=""
shortcut_id=""

case "${1:-}" in
  "") show_menu ;;
  --desktop) mode=desktop; title="${2:-}" ;;
  --list) list_apps; exit 0 ;;
  --custom) custom="${2:?falta o nome do app}"; mode=custom ;;
  --program) program="${2:?falta o caminho do programa}"; title="${3:-}"; mode=program ;;
  --apps) cmd_apps; exit 0 ;;
  --picker) cmd_picker ;;
  --shortcut) cmd_shortcut "${2:-}"; exit 0 ;;
  --shortcut-path)
    create_shortcut "${2:?falta o nome do app}" "${3:?falta o caminho do programa}" "" ""
    exit 0
    ;;
  --shortcut-launch) shortcut_id="${2:?falta o id do atalho}"; mode=shortcut-launch ;;
  --help | -h) usage; exit 0 ;;
  -*) die "opção desconhecida: $1" ;;
  *) mode=custom; custom="$1" ;;
esac

icon_override=""
if [[ $mode == desktop ]]; then
  safe_title=$(plain "${title:-Windows (WinBoat)}")
  safe_program=""
else
  if [[ $mode == shortcut-launch ]]; then
    meta="$SHORTCUT_DIR/$shortcut_id.json"
    [[ -r $meta ]] || die "Atalho não encontrado (recrie com --shortcut): $shortcut_id"
    title=$(jq -r '.name // ""' "$meta")
    program=$(jq -r '.path // ""' "$meta")
    if [[ -r "$ICON_DIR/$shortcut_id.png" ]]; then
      icon_override="$ICON_DIR/$shortcut_id.png"
    fi
  elif [[ $mode == custom ]]; then
    entry=$(custom_entry "$custom" || true)
    if [[ -n $entry ]]; then
      IFS=$'\t' read -r title program <<< "$entry"
    elif [[ $custom == *\\* || $custom == *.exe || $custom == */* ]]; then
      program="$custom"
    else
      die "App '$custom' não está nos apps do WinBoat. Use --list para ver os disponíveis."
    fi
  fi
  [[ -n $program ]] || die "Nenhum programa informado."
  base="${program##*\\}"
  base="${base##*/}"
  safe_title=$(plain "${title:-${base%.exe}}")
  safe_program=$(plain "$program")
fi

icon="winboat"
if [[ -n $icon_override ]]; then
  icon="$icon_override"
fi
if [[ $mode != desktop && ${safe_program,,} == "notepad.exe" && -z $icon_override ]]; then
  icon="accessories-text-editor"
fi

user="${WINBOAT_USER:-$(compose_value USERNAME)}"
password="${WINBOAT_PASSWORD:-$(compose_value PASSWORD)}"
[[ -n $user && -n $password ]] || die "Não achei usuário/senha do WinBoat em $COMPOSE."
scale_percent=$(display_scale_percent)

# O Windows 11 Pro só aceita uma sessão RDP: uma segunda conexão derrubaria
# a primeira. Recusa antes de tomar a sessão de outra janela aberta.
if dbus-send --session --print-reply --dest=org.freedesktop.DBus /org/freedesktop/DBus \
    org.freedesktop.DBus.NameHasOwner string:org.wildos.RemoteApp 2>/dev/null | grep -q 'boolean true'; then
  die "Já existe uma janela do Windows aberta (o Windows só aceita uma sessão RDP). Feche-a antes de abrir outra."
fi

if [[ $mode == desktop ]]; then
  open_connection 1
else
  open_connection 0
fi
