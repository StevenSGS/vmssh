# vmssh backend: LXD
#
# LXD is driven by the same lxc client, which is why this backend exists
# separately: a plain lxc install and an installed LXD daemon both provide the
# binary but only one of them has local instances to list. Instances are asked
# from the explicit local: remote so a configured remote does not leak in.

be_lxd_label() { printf '%s\n' 'LXD'; }

be_lxd_available() {
  command -v lxc >/dev/null 2>&1 || return 1
  command -v lxd >/dev/null 2>&1 && return 0
  [ -S /var/snap/lxd/common/lxd/unix.socket ]
}

be_lxd_access() { printf '%s\n' 'exec'; }

lxd_run() {
  lxc "$@" 2>/dev/null
}

be_lxd_list() {
  local name state
  while IFS=',' read -r name state _; do
    name=$(printf '%s' "$name" | tr -d '"')
    state=$(printf '%s' "$state" | tr -d '"')
    [ -n "$name" ] || continue
    case "$state" in
      RUNNING) state=running ;;
      *) state=stopped ;;
    esac
    printf '%s\t%s\t%s\n' "$name" "$state" "lxd"
  done < <(lxd_run list local: --format csv -c ns)
}

be_lxd_running() {
  local id=$1 state
  state=$(lxd_run list local: --format csv -c s "$id")
  case "$state" in
    *RUNNING*) return 0 ;;
  esac
  return 1
}

be_lxd_dir() { printf '%s\n' 'lxd'; }

be_lxd_start() {
  local id=$1
  lxd_run start "local:$id" >/dev/null
}

be_lxd_exec() {
  local id=$1
  shift
  [ "$#" -gt 0 ] || set -- sh
  exec lxc exec "local:$id" -- "$@"
}

be_lxd_resolve() {
  local alias=$1
  be_lxd_list | awk -F'\t' -v a="$alias" '$1 == a { print $1; exit }'
}
