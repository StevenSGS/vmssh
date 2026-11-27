# vmssh backend: LXC (system containers)
#
# A system container runs its own init, so "starting" and "exec-ing" are the
# whole lifecycle. There is no image-based sshd to rely on, hence exec mode.

be_lxc_label() { printf '%s\n' 'LXC'; }

be_lxc_available() {
  command -v lxc >/dev/null 2>&1
}

be_lxc_access() { printf '%s\n' 'exec'; }

lxc_run() {
  lxc "$@" 2>/dev/null
}

# -c ns asks for the two columns this needs and nothing else. The csv format
# wraps values in quotes, which is stripped here rather than trusted away.
be_lxc_list() {
  local name state
  while IFS=',' read -r name state _; do
    name=$(printf '%s' "$name" | tr -d '"')
    state=$(printf '%s' "$state" | tr -d '"')
    [ -n "$name" ] || continue
    case "$state" in
      RUNNING) state=running ;;
      *) state=stopped ;;
    esac
    printf '%s\t%s\t%s\n' "$name" "$state" "lxc"
  done < <(lxc_run list --format csv -c ns)
}

be_lxc_running() {
  local id=$1 state
  state=$(lxc_run list --format csv -c s "$id")
  case "$state" in
    *RUNNING*) return 0 ;;
  esac
  return 1
}

be_lxc_dir() { printf '%s\n' 'lxc'; }

be_lxc_start() {
  local id=$1
  lxc start "$id" >/dev/null 2>&1
}

be_lxc_exec() {
  local id=$1
  shift
  [ "$#" -gt 0 ] || set -- sh
  if [ -t 0 ] && [ -t 1 ]; then
    exec lxc exec "$id" -- "$@"
  fi
  exec lxc exec "$id" -- "$@"
}

be_lxc_resolve() {
  local alias=$1
  be_lxc_list | awk -F'\t' -v a="$alias" '$1 == a { print $1; exit }'
}
