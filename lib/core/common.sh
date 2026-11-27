# vmssh — core library
#
# Shared helpers: configuration, the registry, the SSH config file, locking and
# port allocation. Everything here is backend-agnostic; anything that knows how
# to talk to a specific hypervisor lives in lib/backends/.
#
# Sourced by bin/vmssh. Not executable on its own.

# ---------------------------------------------------------------- defaults ----

VMSSH_HOME="${VMSSH_HOME:-${XDG_CONFIG_HOME:-$HOME/.config}/vmssh}"
VMSSH_STATE="${VMSSH_STATE:-${XDG_STATE_HOME:-$HOME/.local/state}/vmssh}"
VMSSH_SSH_CONFIG="${VMSSH_SSH_CONFIG:-$HOME/.ssh/config}"
VMSSH_KNOWN_HOSTS="${VMSSH_KNOWN_HOSTS:-$VMSSH_STATE/known_hosts}"
VMSSH_REGISTRY="$VMSSH_STATE/registry.tsv"
VMSSH_BACKUP_DIR="$VMSSH_STATE/backups"
VMSSH_KEY_PREFIX="${VMSSH_KEY_PREFIX:-id_$(whoami)_vm}"
VMSSH_PORT_MIN="${VMSSH_PORT_MIN:-22200}"
VMSSH_PORT_MAX="${VMSSH_PORT_MAX:-22299}"
VMSSH_USER_DEFAULT="${VMSSH_USER_DEFAULT:-}"
VMSSH_ASKPASS_NAME="${VMSSH_ASKPASS_NAME:-vm-askpass}"

log() { printf '%s\n' "$*" >&2; }
die() { log "vmssh: $*"; exit 1; }
warn() { log "vmssh: $*"; }

# --------------------------------------------------------------- askpass ------

# Graphical password helper. Picks whichever dialog exists rather than hardcoding
# one, and falls back to the terminal when there is no display.
askpass_bin() {
  local c
  for c in zenity kdialog yad; do
    command -v "$c" >/dev/null 2>&1 && printf '%s\n' "$c" && return 0
  done
  return 1
}

askpass_script() {
  local dir="${XDG_BIN_HOME:-$HOME/.local/bin}"
  printf '%s/%s\n' "$dir" "$VMSSH_ASKPASS_NAME"
}

# The script that runs on the guest. It receives the password prompt as $1 and
# only ever talks to the local display, so the secret stays on the encrypted
# channel.
write_askpass_script() {
  local target dir
  dir=$(dirname "$(askpass_script)")
  mkdir -p "$dir" 2>/dev/null || die "cannot create $dir"

  cat >"$target.tmp.$$" <<'EOF'
#!/bin/sh
# Graphical askpass used by sudo inside a VM. Autodetects the Wayland socket
# and the D-Bus address because a session started by a compositor and one
# started by a supervisor often differ in both.
set -u
runtime="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
export XDG_RUNTIME_DIR="$runtime"

if [ -z "${WAYLAND_DISPLAY:-}" ] || [ ! -S "$runtime/$WAYLAND_DISPLAY" ]; then
  for sock in "$runtime"/wayland-[0-9]*; do
    [ -S "$sock" ] || continue
    WAYLAND_DISPLAY=${sock##*/}
    export WAYLAND_DISPLAY
    break
  done
done

[ -S "$runtime/bus" ] && export DBUS_SESSION_BUS_ADDRESS="unix:path=$runtime/bus"

title="${1:-${ASKPASS_TITLE:-sudo}}"
for tool in zenity kdialog yad; do
  command -v "$tool" >/dev/null 2>&1 || continue
  case "$tool" in
    zenity)  exec zenity --password --title="$title" ;;
    kdialog) exec kdialog --password "$title" ;;
    yad)     exec yad --entry --hide-text --title="$title" ;;
  esac
done

if [ -t 0 ] && [ -t 1 ]; then
  printf '%s: ' "$title" >&2
  stty -echo 2>/dev/null || true
  IFS= read -r answer || true
  stty echo 2>/dev/null || true
  printf '\n' >&2
  printf '%s\n' "$answer"
  exit 0
fi

echo "vm-askpass: no graphical helper available" >&2
exit 1
EOF

  mv "$target.tmp.$$" "$target"
  chmod 700 "$target"
  printf '%s\n' "$target"
}

# --------------------------------------------------------------- registry -----

# The registry is a TSV because it must survive being read by awk, sed and a
# human with no parser in between. Columns:
#
#   id  backend  scope  library  port  user  key  headless  endpoint  native  access
#
# access is one of forward, direct or exec. It is the last column on purpose:
# a registry written by an older vmssh has no eleventh field, and every reader
# falls back to "forward", which is what those entries actually are.
#
registry_init() {
  mkdir -p "$VMSSH_STATE" "$VMSSH_BACKUP_DIR" 2>/dev/null || die "cannot create $VMSSH_STATE"
  chmod 700 "$VMSSH_STATE" 2>/dev/null || true
  [ -f "$VMSSH_REGISTRY" ] || : >"$VMSSH_REGISTRY"
}

registry_field_index() {
  case "$1" in
    id) printf '1\n' ;;
    backend) printf '2\n' ;;
    scope) printf '3\n' ;;
    library) printf '4\n' ;;
    port) printf '5\n' ;;
    user) printf '6\n' ;;
    key) printf '7\n' ;;
    headless) printf '8\n' ;;
    endpoint) printf '9\n' ;;
    native) printf '10\n' ;;
    access) printf '11\n' ;;
    *) return 1 ;;
  esac
}

registry_get() {
  local id=$1 field=$2 idx
  [ -f "$VMSSH_REGISTRY" ] || return 0
  idx=$(registry_field_index "$field") || return 0
  case "$idx" in
    ''|*[!0-9]*) return 0 ;;
  esac
  awk -F'\t' -v id="$id" -v i="$idx" '$1 == id { print $i; exit }' "$VMSSH_REGISTRY" 2>/dev/null
}

registry_set() {
  local id=$1 backend=$2 scope=$3 library=$4 port=$5 user=$6 key=$7 headless=$8 endpoint=$9 native=${10:-} access=${11:-forward}
  local tmp
  [ -n "$access" ] || access=forward
  tmp="$VMSSH_REGISTRY.tmp.$$"
  awk -F'\t' -v id="$id" '$1 != id' "$VMSSH_REGISTRY" >"$tmp" 2>/dev/null || : >"$tmp"
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
    "$id" "$backend" "$scope" "$library" "$port" "$user" "$key" "$headless" "$endpoint" "$native" "$access" >>"$tmp"
  sort -t"$(printf '\t')" -k1,1 "$tmp" >"$VMSSH_REGISTRY"
  rm -f "$tmp"
}

registry_delete() {
  local id=$1 tmp="$VMSSH_REGISTRY.tmp.$$"
  awk -F'\t' -v id="$id" '$1 != id' "$VMSSH_REGISTRY" >"$tmp" 2>/dev/null || : >"$tmp"
  mv "$tmp" "$VMSSH_REGISTRY"
}

registry_ids() {
  [ -s "$VMSSH_REGISTRY" ] || return 0
  awk -F'\t' 'NF >= 1 && $1 != "" { print $1 }' "$VMSSH_REGISTRY"
}

# ------------------------------------------------------------- ssh blocks -----

# Returns 0 when ~/.ssh/config already has a Host vm-<id> block.
ssh_block_exists() {
  local id=$1
  [ -f "$VMSSH_SSH_CONFIG" ] || return 1
  awk -v want="vm-$id" '
    tolower($1) == "host" {
      found = 0
      for (i = 2; i <= NF; i++) if ($i == want) found = 1
      if (found) exit 0
    }
    END { exit 1 }
  ' "$VMSSH_SSH_CONFIG"
}

ssh_block_get() {
  local id=$1 key=$2
  [ -f "$VMSSH_SSH_CONFIG" ] || return 0
  awk -v want="vm-$id" -v key="$key" '
    tolower($1) == "host" {
      inside = 0
      for (i = 2; i <= NF; i++) if ($i == want) inside = 1
      next
    }
    inside && tolower($1) == tolower(key) { print $2; exit }
  ' "$VMSSH_SSH_CONFIG"
}

ssh_block_meta() {
  local id=$1 key=$2
  [ -f "$VMSSH_SSH_CONFIG" ] || return 0
  awk -v want="vm-$id" -v key="$key" '
    tolower($1) == "host" {
      inside = 0
      for (i = 2; i <= NF; i++) if ($i == want) inside = 1
      next
    }
    inside && tolower($1) == "#" && tolower($2) == tolower(key) {
      sub(/^[[:space:]]*#[[:space:]]*[^[:space:]]+[[:space:]]*/, "")
      print
      exit
    }
  ' "$VMSSH_SSH_CONFIG"
}

backup_ssh_config() {
  [ -f "$VMSSH_SSH_CONFIG" ] || return 0
  mkdir -p "$VMSSH_BACKUP_DIR"
  cp -p "$VMSSH_SSH_CONFIG" "$VMSSH_BACKUP_DIR/ssh_config.$(date +%Y%m%d%H%M%S)"
}

# Replace the whole vm-<id> block, or append it. Idempotent by construction:
# running it twice yields the same file.
#
# host defaults to loopback because that is what a forwarded VM exposes. A
# direct-mode backend passes its own address instead and no port forwarding is
# involved.
ssh_block_write() {
  local id=$1 port=$2 user=$3 key=$4 endpoint=$5 host=${6:-127.0.0.1} extra=$7
  local want="vm-$id" tmp

  backup_ssh_config
  mkdir -p "$(dirname "$VMSSH_SSH_CONFIG")" 2>/dev/null || true
  [ -f "$VMSSH_SSH_CONFIG" ] || : >"$VMSSH_SSH_CONFIG"
  chmod 600 "$VMSSH_SSH_CONFIG" 2>/dev/null || true

  tmp="$VMSSH_SSH_CONFIG.tmp.$$"
  awk -v want="$want" '
    BEGIN { skip = 0 }
    tolower($1) == "host" {
      skip = 0
      for (i = 2; i <= NF; i++) if ($i == want) skip = 1
    }
    skip { next }
    { print }
  ' "$VMSSH_SSH_CONFIG" >"$tmp"

  # Trim trailing blank lines so rewriting a block cannot accumulate them.
  awk 'NF { last = NR } { lines[NR] = $0 }
    END { for (i = 1; i <= last; i++) print lines[i] }' "$tmp" >"$tmp.trimmed"

  {
    if [ -s "$tmp.trimmed" ]; then
      cat "$tmp.trimmed"
      printf '\n\n'
    fi
    printf 'Host %s\n' "$want"
    printf '  HostName %s\n' "$host"
    printf '  Port %s\n' "$port"
    printf '  User %s\n' "$user"
    printf '  IdentityFile %s\n' "$key"
    printf '  IdentitiesOnly yes\n'
    printf '  StrictHostKeyChecking no\n'
    printf '  UserKnownHostsFile %s\n' "$VMSSH_KNOWN_HOSTS"
    printf '  LogLevel ERROR\n'
    printf '  ServerAliveInterval 30\n'
    printf '  # endpoint %s\n' "$endpoint"
    [ -n "$extra" ] && printf '%s\n' "$extra"
  } >"$tmp.new"

  mv "$tmp.new" "$VMSSH_SSH_CONFIG"
  rm -f "$tmp" "$tmp.trimmed"
}

ssh_block_delete() {
  local id=$1 want tmp
  want="vm-$id"
  [ -f "$VMSSH_SSH_CONFIG" ] || return 0
  backup_ssh_config
  tmp="$VMSSH_SSH_CONFIG.tmp.$$"
  awk -v want="$want" '
    tolower($1) == "host" {
      skip = 0
      for (i = 2; i <= NF; i++) if ($i == want) skip = 1
    }
    skip { next }
    { print }
  ' "$VMSSH_SSH_CONFIG" >"$tmp"
  mv "$tmp" "$VMSSH_SSH_CONFIG"
}

ssh_aliases() {
  [ -f "$VMSSH_SSH_CONFIG" ] || return 0
  awk 'tolower($1) == "host" {
    for (i = 2; i <= NF; i++) if ($i ~ /^vm-/) { sub(/^vm-/, "", $i); print $i }
  }' "$VMSSH_SSH_CONFIG"
}

# ------------------------------------------------------------------- keys -----

vm_key_file() { printf '%s/.ssh/%s_%s\n' "$HOME" "$VMSSH_KEY_PREFIX" "$1"; }
vm_key_pub() { printf '%s.pub\n' "$(vm_key_file "$1")"; }

generate_key() {
  local id=$1 key
  key=$(vm_key_file "$id")
  if [ -f "$key" ]; then
    return 0
  fi
  mkdir -p "$(dirname "$key")" || die "cannot create $(dirname "$key")"
  ssh-keygen -q -t ed25519 -f "$key" -N '' -C "vmssh:$id" >/dev/null 2>&1 ||
    die "ssh-keygen failed for $id"
  chmod 600 "$key"
  chmod 644 "$key.pub"
}

# ------------------------------------------------------------------ ports -----

port_open() {
  local port=$1
  probe_port "$port"
}

find_free_port() {
  local p=$VMSSH_PORT_MIN
  while [ "$p" -le "$VMSSH_PORT_MAX" ]; do
    port_open "$p" || { printf '%s\n' "$p"; return 0; }
    p=$((p + 1))
  done
  die "no free port in $VMSSH_PORT_MIN-$VMSSH_PORT_MAX"
}

# True when the port is bound on ANY address, so a wildcard bind also counts.
# Every probe must prove it can see the socket table; a silent "free" from a
# probe that cannot read /proc is how tools end up stealing ports.
probe_port() {
  local port=$1 out
  if command -v ss >/dev/null 2>&1; then
    # A zero status means ss read the table. An empty table is then a real
    # answer ("nothing is listening"), not a failed probe, and treating it as
    # one is how a busybox lsof ends up reporting every port as taken.
    if out=$(ss -ltnH 2>/dev/null); then
      printf '%s\n' "$out" | awk '{print $4}' | awk -F: -v p="$port" \
        '$(NF) == p { found = 1 } END { exit !found }'
      return $?
    fi
  fi
  if command -v lsof >/dev/null 2>&1; then
    # Real lsof always prints a column header. Busybox ships a stub that does
    # not, ignores -i, and answers with open files, so it must not be trusted
    # as a socket table.
    if lsof -nP -iTCP -sTCP:LISTEN 2>/dev/null | head -n 1 | grep -q '^COMMAND'; then
      out=$(lsof -nP -iTCP:"$port" -sTCP:LISTEN 2>/dev/null | awk 'NR > 1')
      [ -n "$out" ] && return 0
      return 1
    fi
  fi
  if command -v netstat >/dev/null 2>&1; then
    out=$(netstat -an 2>/dev/null)
    if printf '%s\n' "$out" | grep -q 'LISTEN'; then
      printf '%s\n' "$out" | awk -v p="$port" '
        { for (i = 1; i <= NF; i++) if ($i ~ ("[.:]" p "$")) { found = 1; exit } }
        END { exit !found }
      '
      return $?
    fi
  fi
  if command -v nc >/dev/null 2>&1; then
    nc -z 127.0.0.1 "$port" >/dev/null 2>&1
    return $?
  fi
  return 1
}

port_on_loopback() {
  local port=$1 out
  if command -v ss >/dev/null 2>&1; then
    if out=$(ss -ltnH 2>/dev/null); then
      printf '%s\n' "$out" | awk '{print $4}' | grep -qx "127.0.0.1:$port"
      return $?
    fi
  fi
  if command -v lsof >/dev/null 2>&1; then
    if lsof -nP -iTCP -sTCP:LISTEN 2>/dev/null | head -n 1 | grep -q '^COMMAND'; then
      lsof -nP -iTCP:"$port" -sTCP:LISTEN 2>/dev/null | grep -q '127\.0\.0\.1'
      return $?
    fi
  fi
  if command -v nc >/dev/null 2>&1; then
    nc -z 127.0.0.1 "$port" >/dev/null 2>&1
    return $?
  fi
  return 1
}

# ------------------------------------------------------------------ locks -----

# One lock for the whole state directory. Every mutating command takes it, so
# two concurrent "vmssh connect" calls cannot rewrite ~/.ssh/config at once.
with_lock() {
  local lockfile="$VMSSH_STATE/.lock"
  mkdir -p "$VMSSH_STATE" 2>/dev/null || true
  # No redirects on the exec line: exec makes redirects permanent for the whole
  # shell, so "exec 9>f 2>/dev/null" would silence stderr from here on and hide
  # every later error.
  if ! exec 9>"$lockfile"; then
    die "cannot open $lockfile"
  fi
  if command -v flock >/dev/null 2>&1; then
    flock -w 30 9 || die "another vmssh process holds the lock"
  fi
}

release_lock() {
  # Any child forked while the lock was held inherited fd 9 and would keep the
  # lock alive after we exit. Backends do start daemons, so children close it
  # explicitly with "exec 9>&-".
  exec 9>&- 2>/dev/null || true
}

# ---------------------------------------------------------------- helpers -----

slugify() {
  printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | sed -e 's/[^a-z0-9._-]/-/g' -e 's/--*/-/g' -e 's/^-//' -e 's/-$//'
}

normalize_id() {
  local id=$1
  id=${id#vm-}
  [ -n "$id" ] || die "empty id"
  printf '%s\n' "$id"
}

# A registry id is unique. Two hypervisors can both have a VM called "dev", so
# the second one becomes "dev-2" instead of silently overwriting the first.
unique_id() {
  local base=$1 n=2 candidate
  # Two statements on purpose: "local base=$1 candidate=$base" expands $base
  # before the assignment lands, so candidate would start empty.
  candidate=$base
  while [ -n "$(registry_get "$candidate" id)" ]; do
    candidate="$base-$n"
    n=$((n + 1))
  done
  printf '%s\n' "$candidate"
}

backend_names() {
  local f name
  for f in "$VMSSH_LIB/backends"/*.sh; do
    [ -f "$f" ] || continue
    name=$(basename "$f" .sh)
    case "$name" in
      contract) continue ;;
    esac
    printf '%s\n' "$name"
  done
}
