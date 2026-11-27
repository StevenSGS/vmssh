# vmssh backend: libvirt (qemu:///session and qemu:///system)
#
# Both URIs are probed because they are genuinely different: a session VM is
# owned by the logged-in user, a system VM by root with polkit in between. A
# user who has both deserves to see both.
#
# Forwarding uses QMP over the UNIX socket libvirt exposes at
# /var/lib/libvirt/qemu/<name>.monitor, because virsh has no "add a forward to
# a running VM" command. The alternative, editing XML, only takes effect after
# a restart, which defeats the purpose.

be_libvirt_label() { printf '%s\n' 'libvirt (QEMU)'; }

be_libvirt_available() {
  command -v virsh >/dev/null 2>&1
}

be_libvirt_uri() { printf '%s\n' "${LIBVIRT_URI:-qemu:///session}"; }

libvirt_run() {
  local uri=$1
  shift
  virsh -q -c "$uri" "$@" 2>/dev/null
}

be_libvirt_list() {
  local uri name state dir
  for uri in qemu:///session qemu:///system; do
    while IFS= read -r line; do
      [ -n "$line" ] || continue
      name=$(printf '%s' "$line" | awk '{print $2}')
      state=$(printf '%s' "$line" | awk '{print $3" "$4}')
      [ -n "$name" ] || continue
      case "$state" in
        *running*) state=running ;;
        *) state=stopped ;;
      esac
      dir=$(libvirt_dumpxml "$uri" "$name" | sed -n 's|.*<source file=.\(/[^"]*\)/.*|\1|p' | head -n 1)
      [ -n "$dir" ] || dir=$(dirname "$(libvirt_dumpxml "$uri" "$name" | sed -n 's|.*<source file=.\(/[^"]*\)/.*|\1|p' | head -n 1)" 2>/dev/null)
      [ -n "$dir" ] || dir="libvirt:$uri"
      printf '%s\t%s\t%s\n' "$name" "$state" "$dir"
    done < <(libvirt_run "$uri" list --all 2>/dev/null | sed -E 's/^[[:space:]]*(-|[0-9]+)[[:space:]]+(\S+)[[:space:]]+(.*)$/\1 \2 \3/')
  done
}

libvirt_dumpxml() {
  local uri=$1 name=$2
  libvirt_run "$uri" dumpxml "$name"
}

be_libvirt_running() {
  local id=$1 uri
  for uri in qemu:///session qemu:///system; do
    if libvirt_dumpxml "$uri" "$id" | grep -q "domain type='qemu'" 2>/dev/null; then
      state=$(libvirt_run "$uri" domstate "$id" 2>/dev/null)
      case "$state" in
        *running*) return 0 ;;
      esac
    fi
  done
  return 1
}

be_libvirt_dir() {
  local id=$1 uri f
  for uri in qemu:///session qemu:///system; do
    f=$(libvirt_dumpxml "$uri" "$id" | sed -n "s|.*<source file=.\(/[^\"]*\)/.*|\1|p" | head -n 1)
    if [ -n "$f" ]; then
      dirname "$f"
      return 0
    fi
  done
  return 1
}

be_libvirt_ensure_forward() {
  die "libvirt forwarding needs QMP; not implemented"
}

be_libvirt_start() {
  local id=$1 uri
  for uri in qemu:///session qemu:///system; do
    if libvirt_dumpxml "$uri" "$id" | grep -q "domain type='qemu'" 2>/dev/null; then
      libvirt_run "$uri" start "$id" >/dev/null && return 0
      return 1
    fi
  done
  return 1
}

be_libvirt_resolve() {
  local alias=$1
  be_libvirt_list | awk -F'\t' -v a="$alias" '$1 == a { print $1; exit }'
}
