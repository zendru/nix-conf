# Executa um comando num serviço systemd transiente do usuário, fora do cgroup
# de quem chamou. É usado pelos botões do SwayNC para que um restart/crash do
# swaync.service não mate pickers, temas ou o swaybg iniciado por eles.
name="${1:-app}"
shift
[ "$#" -gt 0 ] || exit 1

command_path="$(command -v "$1")" || exit 1
shift

unit="wildos-${name}-$(date +%s%N)-$$"
exec systemd-run --user --collect --quiet \
  --unit="$unit" \
  --description="Wild OS: $name" \
  --setenv="HOME=$HOME" \
  --setenv="XDG_CONFIG_HOME=${XDG_CONFIG_HOME:-$HOME/.config}" \
  --setenv="XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}" \
  --setenv="WAYLAND_DISPLAY=${WAYLAND_DISPLAY:-wayland-0}" \
  --setenv="QT_QPA_PLATFORMTHEME=${QT_QPA_PLATFORMTHEME:-umbriel}" \
  -- "$command_path" "$@"
