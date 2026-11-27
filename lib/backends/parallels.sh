# vmssh backend: Parallels Desktop
#
# Parallels publishes the configured guest address with the VM list, so there
# is no separate lookup and no forwarding: the alias uses the address directly.

be_parallels_label() { printf '%s\n' 'Parallels Desktop'; }

be_parallels_available() {
  command -v prlctl >/dev/null 2>&1
}

be_parallels_access() { printf '%s\n' 'direct'; }

parallels_run() {
  prlctl "$@" 2>/dev/null
}

be_parallels_list() {
  local name state ip
  while IFS=' ' read -r name state ip; do
    [ -n "$name" ] || continue
    [ "$name" = Name ] && continue
    case "$state" in
      running) state=running ;;
      *) state=stopped ;;
    esac
    printf '%s\t%s\t%s\n' "$name" "$state" "parallels"
  done < <(parallels_run list -a -o name,status,ip_configured)
}

be_parallels_running() {
  local id=$1 state
  state=$(parallels_run list -a -o name,status | awk -v id="$id" '$1 == id { print $2; exit }')
  [ "$state" = running ]
}

be_parallels_dir() { printf '%s\n' 'parallels'; }

be_parallels_start() {
  local id=$1
  parallels_run start "$id" >/dev/null
}

be_parallels_endpoint() {
  local id=$1 ip
  ip=$(parallels_run list -f -o ip_configured "$id" | tr -d '[:space:]')
  if [ -z "$ip" ] || [ "$ip" = "-" ]; then
    warn "parallels: $id has no configured address; is the guest running?"
    return 1
  fi
  printf '%s\t22\n' "$ip"
}

be_parallels_resolve() {
  local alias=$1
  be_parallels_list | awk -F'\t' -v a="$alias" '$1 == a { print $1; exit }'
}
