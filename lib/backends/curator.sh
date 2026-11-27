# vmssh backend: vm-curator
#
# vm-curator owns a library directory and writes one directory per VM with a
# vm-curator.toml and a qemu.sock. The library path is read from the tool's own
# config so a user who moved it is still found; the fallback is deliberately
# generic, not someone's home directory.

be_curator_label() { printf '%s\n' 'vm-curator'; }

be_curator_lib() {
  local p=""
  if [ -n "${VMCURATOR_LIB:-}" ]; then
    printf '%s\n' "$VMCURATOR_LIB"
    return 0
  fi
  if [ -f "${XDG_CONFIG_HOME:-$HOME/.config}/vm-curator/config.toml" ]; then
    p=$(awk -F'"' '/^[[:space:]]*vm_library_path[[:space:]]*=/{print $2; exit}' \
      "${XDG_CONFIG_HOME:-$HOME/.config}/vm-curator/config.toml" 2>/dev/null)
  fi
  if [ -z "$p" ] && [ -f "$HOME/.config/vm-curator/config.toml" ]; then
    p=$(awk -F'"' '/^[[:space:]]*vm_library_path[[:space:]]*=/{print $2; exit}' \
      "$HOME/.config/vm-curator/config.toml" 2>/dev/null)
  fi
  printf '%s\n' "${p:-${XDG_DATA_HOME:-$HOME/.local/share}/vm-curator/vms}"
}

be_curator_available() {
  [ -d "$(be_curator_lib)" ] || command -v vm-curator >/dev/null 2>&1
}

be_curator_list() {
  local lib dir name state
  lib=$(be_curator_lib)
  [ -d "$lib" ] || return 0
  for dir in "$lib"/*/; do
    [ -f "$dir/vm-curator.toml" ] || continue
    name=$(basename "$dir")
    if [ -S "$dir/qemu.sock" ] || pgrep -f "guest=$name" >/dev/null 2>&1; then
      state=running
    else
      state=stopped
    fi
    printf '%s\t%s\t%s\n' "$name" "$state" "${dir%/}"
  done
}

be_curator_dir() {
  local id=$1 dir
  dir="$(be_curator_lib)/$id"
  [ -d "$dir" ] && printf '%s\n' "$dir" && return 0
  return 1
}

be_curator_socket() {
  local dir
  dir=$(be_curator_dir "$1") || return 1
  [ -S "$dir/qemu.sock" ] && printf '%s\n' "$dir/qemu.sock" && return 0
  return 1
}

be_curator_running() {
  be_curator_socket "$1" >/dev/null 2>&1
}

be_curator_ensure_forward() {
  local id=$1 port=$2 sock
  sock=$(be_curator_socket "$id") || die "vm-curator VM $id is not running"
  {
    printf '%s\n' '{"execute":"qmp_capabilities"}'
    printf '%s\n' "{\"execute\":\"human-monitor-command\",\"arguments\":{\"command-line\":\"hostfwd_add tcp:127.0.0.1:$port-:22\"}}"
    sleep 0.4
  } | socat - UNIX-CONNECT:"$sock" >/dev/null 2>&1 || true
}

be_curator_start() {
  local id=$1
  command -v vm-curator >/dev/null 2>&1 || return 1
  ( exec 9>&- 2>/dev/null; nohup vm-curator start "$id" >/dev/null 2>&1 & )
  return 0
}

be_curator_resolve() {
  local alias=$1
  be_curator_list | awk -F'\t' -v a="$alias" '$1 == a { print $1; exit }'
}
