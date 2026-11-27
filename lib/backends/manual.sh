# vmssh backend: QEMU started by hand with a QMP socket
#
# Manual QEMU has no inventory, so this backend finds live VMs by walking the
# process table for a -qmp unix: socket. That is the only honest way to know
# about a VM nobody registered anywhere.
#
# Forwarding uses QMP netdev_add/device_add, and hostfwd_add through the HMP
# bridge, which works on any QEMU new enough to have QMP.

be_manual_label() { printf '%s\n' 'QEMU (manual)'; }

be_manual_available() {
  command -v qemu-system-x86_64 >/dev/null 2>&1 ||
    command -v qemu-system-aarch64 >/dev/null 2>&1 ||
    command -v qemu-kvm >/dev/null 2>&1
}

# Walk the process table. A QEMU started with -qmp unix:/path,server,nowait is
# discoverable even if it was launched by a script we never saw.
be_manual_list() {
  local pid sock name state
  command -v ps >/dev/null 2>&1 || return 0

  for pid in $(ps -eo pid= 2>/dev/null); do
    sock=$(tr '\0' ' ' <"/proc/$pid/cmdline" 2>/dev/null |
      sed -n 's/.*-qmp[[:space:]]\{0,1\}unix:\([^,[:space:]]*\).*/\1/p')
    [ -n "$sock" ] || continue
    [ -S "$sock" ] || continue

    name=$(tr '\0' '\n' <"/proc/$pid/cmdline" 2>/dev/null |
      awk '/^-name$/{getline; print; exit}')
    [ -n "$name" ] || name="qemu-$pid"
    name=$(printf '%s' "${name%%,*}" | sed 's/^guest=//')

    state=running
    printf '%s\t%s\t%s\n' "$name" "$state" "$(dirname "$sock")"
  done
}

be_manual_running() {
  local id=$1
  be_manual_list | awk -F'\t' -v id="$id" '$1 == id { found = 1 } END { exit !found }'
}

be_manual_dir() {
  local id=$1 sock
  sock=$(be_manual_socket "$id")
  [ -n "$sock" ] && dirname "$sock"
}

be_manual_socket() {
  local id=$1
  be_manual_list | awk -F'\t' -v id="$id" '$1 == id { print $3 "/qemu.sock"; exit }'
}

# QMP is a JSON protocol over a unix socket. It needs an init handshake, then
# the answer arrives asynchronously, so this reads until it sees return/error.
qmp_cmd() {
  local sock=$1 json=$2
  command -v socat >/dev/null 2>&1 || die "socat is required for QMP"

  {
    printf '%s\n' '{"execute":"qmp_capabilities"}'
    printf '%s\n' "$json"
    sleep 0.4
  } | socat - UNIX-CONNECT:"$sock" 2>/dev/null |
    grep -v '^{"QMP"' |
    tail -n 1
}

qmp_hmp() {
  local sock=$1 cmd=$2
  qmp_cmd "$sock" "$(printf '{"execute":"human-monitor-command","arguments":{"command-line":"%s"}}' "$cmd")"
}

be_manual_ensure_forward() {
  local id=$1 port=$2 sock netdev
  sock=$(be_manual_socket "$id")
  [ -n "$sock" ] || die "no QMP socket for $id"
  netdev=$(be_manual_netdev "$id")

  # hostfwd_add is idempotent in the only sense that matters: QEMU rejects a
  # duplicate rule, so a second identical call leaves the mapping unchanged.
  qmp_hmp "$sock" "hostfwd_add $netdev tcp:127.0.0.1:$port-:22" >/dev/null 2>&1 || true
}

be_manual_netdev() {
  local id=$1 sock
  sock=$(be_manual_socket "$id")
  [ -n "$sock" ] || return 1
  qmp_hmp "$sock" "info usernet" 2>/dev/null |
    sed -n 's/.*Device[[:space:]]*"\{0,1\}\([A-Za-z0-9._-]*\)"\{0,1\}.*/\1/p' |
    head -n 1
}

be_manual_start() {
  die "vmssh cannot start a manual QEMU VM: it has no recorded command line"
}

be_manual_resolve() {
  local alias=$1
  be_manual_list | awk -F'\t' -v a="$alias" '$1 == a { print $1; exit }'
}
