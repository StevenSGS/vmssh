# vmssh backend: FreeBSD jails
#
# A jail shares the host kernel and has no network of its own in the common
# case, so exec is the only access mode. jls is part of the base system, which
# makes its presence the honest availability check.

be_jails_label() { printf '%s\n' 'FreeBSD jails'; }

be_jails_available() {
  command -v jls >/dev/null 2>&1
}

be_jails_access() { printf '%s\n' 'exec'; }

be_jails_list() {
  local name state
  # The header row is dropped: it is the literal "name state", never a jail.
  while read -r name state; do
    [ -n "$name" ] || continue
    [ "$name" = name ] && continue
    case "$state" in
      ACTIVE) state=running ;;
      *) state=stopped ;;
    esac
    printf '%s\t%s\t%s\n' "$name" "$state" "jails"
  done < <(jls -h name state 2>/dev/null)
}

# jls only knows running jails. A stopped jail is still a jail when its config
# exists, so a missing entry is not "stopped" but "unknown", and the caller is
# told so by a non-zero status on "running" alone.
be_jails_running() {
  local id=$1
  jls -h name 2>/dev/null | awk -v id="$id" '$1 == id { f = 1 } END { exit !f }'
}

be_jails_dir() { printf '%s\n' '/usr/local/etc/jail.conf'; }

be_jails_start() {
  local id=$1
  service jail start "$id" >/dev/null 2>&1
}

be_jails_exec() {
  local id=$1
  shift
  [ "$#" -gt 0 ] || set -- sh
  exec jexec "$id" "$@"
}

be_jails_resolve() {
  local alias=$1
  be_jails_list | awk -F'\t' -v a="$alias" '$1 == a { print $1; exit }'
}
