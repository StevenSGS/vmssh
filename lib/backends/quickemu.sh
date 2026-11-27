# vmssh backend: quickemu
#
# quickemu keeps one directory per VM with a .conf file and its own QMP socket
# once running. Stopped VMs are only discoverable from the directory layout,
# which is why listing never depends on the socket existing.

be_quickemu_label() { printf '%s\n' 'quickemu'; }

QUICKEMU_ROOTS="${QUICKEMU_ROOTS:-$HOME/.local/share/quickemu:$HOME/quickemu:$HOME/VMs/quickemu}"

quickemu_roots() {
  printf '%s\n' "$QUICKEMU_ROOTS" | tr ':' '\n'
}

be_quickemu_available() {
  command -v quickemu >/dev/null 2>&1 || [ -d "$HOME/.local/share/quickemu" ]
}

be_quickemu_list() {
  local root dir name state conf
  for root in $(quickemu_roots); do
    [ -d "$root" ] || continue
    for dir in "$root"/*/; do
      [ -d "$dir" ] || continue
      conf=$(find "$dir" -maxdepth 1 -name '*.conf' -print 2>/dev/null | head -n 1)
      [ -n "$conf" ] || continue
      name=$(basename "$conf" .conf)
      if [ -S "$dir/$name-monitor.socket" ] || [ -S "$dir/qemu.sock" ]; then
        state=running
      elif pgrep -f "guest=$name" >/dev/null 2>&1; then
        state=running
      else
        state=stopped
      fi
      printf '%s\t%s\t%s\n' "$name" "$state" "${dir%/}"
    done
  done
}

be_quickemu_dir() {
  local id=$1 root dir
  for root in $(quickemu_roots); do
    for dir in "$root"/*/; do
      [ -f "$dir/$id.conf" ] && printf '%s\n' "${dir%/}" && return 0
    done
  done
  return 1
}

be_quickemu_socket() {
  local id=$1 dir
  dir=$(be_quickemu_dir "$id") || return 1
  for candidate in "$dir/$id-monitor.socket" "$dir/qemu.sock"; do
    [ -S "$candidate" ] && printf '%s\n' "$candidate" && return 0
  done
  return 1
}

be_quickemu_running() {
  local id=$1
  be_quickemu_socket "$id" >/dev/null 2>&1 && return 0
  pgrep -f "guest=$id" >/dev/null 2>&1
}

be_quickemu_ensure_forward() {
  local id=$1 port=$2 sock netdev
  sock=$(be_quickemu_socket "$id") || die "quickemu VM $id is not running; start it first"
  netdev=$(be_quickemu_netdev "$id")
  [ -n "$netdev" ] || netdev=nic0

  {
    printf '%s\n' '{"execute":"qmp_capabilities"}'
    printf '%s\n' "{\"execute\":\"human-monitor-command\",\"arguments\":{\"command-line\":\"hostfwd_add $netdev tcp:127.0.0.1:$port-:22\"}}"
    sleep 0.4
  } | socat - UNIX-CONNECT:"$sock" >/dev/null 2>&1 || true
}

be_quickemu_netdev() {
  local id=$1 sock
  sock=$(be_quickemu_socket "$id") || return 1
  {
    printf '%s\n' '{"execute":"qmp_capabilities"}'
    printf '%s\n' '{"execute":"human-monitor-command","arguments":{"command-line":"info usernet"}}'
    sleep 0.4
  } | socat - UNIX-CONNECT:"$sock" 2>/dev/null |
    sed -n 's/.*[Dd]evice[[:space:]]*"\{0,1\}\([A-Za-z0-9._-]*\)"\{0,1\}.*/\1/p' |
    head -n 1
}

be_quickemu_start() {
  local id=$1 dir
  dir=$(be_quickemu_dir "$id") || return 1
  [ -f "$dir/$id.conf" ] || return 1
  ( cd "$dir" && exec 9>&- && nohup quickemu --vm "$id.conf" --display none >/dev/null 2>&1 & )
  return 0
}

be_quickemu_resolve() {
  local alias=$1
  be_quickemu_list | awk -F'\t' -v a="$alias" '$1 == a { print $1; exit }'
}
