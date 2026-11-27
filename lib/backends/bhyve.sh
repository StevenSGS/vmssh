# vmssh backend: bhyve via vm-bhyve
#
# vm-bhyve keeps its guests under a datastore and gives each one an address on
# a virtual switch, so there is no forwarding. "vm info" reports that address
# once the guest has booted and the DHCP lease exists.

be_bhyve_label() { printf '%s\n' 'bhyve (vm-bhyve)'; }

be_bhyve_available() {
  command -v vm >/dev/null 2>&1 || return 1
  vm list >/dev/null 2>&1
}

be_bhyve_access() { printf '%s\n' 'direct'; }

bhyve_run() {
  vm "$@" 2>/dev/null
}

# STATE is the last column and is the only one with a fixed meaning here;
# everything to its left is a free-form datastore name.
be_bhyve_list() {
  while read -r line; do
    [ -n "$line" ] || continue
    [ "${line%%[[:space:]]*}" = NAME ] && continue
    printf '%s\n' "$line" | awk '
      { state = $NF; name = $1 }
      state == "Running" { print name "\trunning\tbhyve" }
      state != "Running" { print name "\tstopped\tbhyve" }
    '
  done < <(bhyve_run list)
}

be_bhyve_running() {
  local id=$1 state
  state=$(bhyve_run info "$id" | sed -n 's/^[[:space:]]*state:[[:space:]]*//p' | head -n 1)
  [ "$state" = running ]
}

be_bhyve_dir() { printf '%s\n' 'bhyve'; }

be_bhyve_start() {
  local id=$1
  bhyve_run start "$id" >/dev/null
}

be_bhyve_endpoint() {
  local id=$1 ip
  ip=$(bhyve_run info "$id" | sed -n 's/.*ip: *//p' | head -n 1 | tr -d '[:space:]')
  [ -n "$ip" ] || { warn "bhyve: $id has no address yet; is the guest up?"; return 1; }
  printf '%s\t22\n' "$ip"
}

be_bhyve_resolve() {
  local alias=$1
  be_bhyve_list | awk -F'\t' -v a="$alias" '$1 == a { print $1; exit }'
}
