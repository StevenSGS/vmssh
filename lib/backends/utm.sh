# vmssh backend: UTM
#
# UTM fronts QEMU on macOS and gives each guest an address on a shared network,
# so no forwarding is needed. utmctl lists every VM, running or not.

be_utm_label() { printf '%s\n' 'UTM'; }

be_utm_available() {
  command -v utmctl >/dev/null 2>&1
}

be_utm_access() { printf '%s\n' 'direct'; }

utm_run() {
  utmctl "$@" 2>/dev/null
}

# Columns are UUID, status, name; the name may contain spaces, so it is
# everything after the first two fields.
be_utm_list() {
  local line state name
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    [ "${line%% *}" = UUID ] && continue
    state=$(printf '%s' "$line" | awk '{ print $2 }')
    name=$(printf '%s' "$line" | awk '{ $1 = ""; $2 = ""; sub(/^[[:space:]]+/, ""); print }')
    [ -n "$name" ] || continue
    case "$state" in
      started|running) state=running ;;
      *) state=stopped ;;
    esac
    printf '%s\t%s\t%s\n' "$name" "$state" "utm"
  done < <(utm_run list)
}

be_utm_running() {
  local id=$1 state
  state=$(be_utm_list | awk -F'\t' -v id="$id" '$1 == id { print $2; exit }')
  [ "$state" = running ]
}

be_utm_dir() { printf '%s\n' 'utm'; }

be_utm_start() {
  local id=$1
  utm_run start "$id" >/dev/null
}

be_utm_endpoint() {
  local id=$1 ip
  ip=$(utm_run ip-address "$id" | tr -d '[:space:]')
  if [ -z "$ip" ] || [ "$ip" = "-" ]; then
    warn "utm: $id reported no address; is the guest running?"
    return 1
  fi
  printf '%s\t22\n' "$ip"
}

be_utm_resolve() {
  local alias=$1
  be_utm_list | awk -F'\t' -v a="$alias" '$1 == a { print $1; exit }'
}
