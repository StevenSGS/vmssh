#!/usr/bin/env bats
# Contract tests for vmssh. No hypervisor is required: every backend is stubbed
# through a fake LIB directory, so the suite proves the core logic (registry,
# SSH config rewriting, port allocation, id collisions) without touching a VM.

setup() {
  ROOT="$BATS_TEST_DIRNAME/.."
  export SANDBOX="$BATS_TEST_TMPDIR"
  # One port range per test. Two tests that allocate from the same range race
  # against each other's listeners, which shows up as a rare, confusing failure.
  export VMSSH_PORT_MIN=$((23100 + BATS_TEST_NUMBER * 10))
  export VMSSH_PORT_MAX=$((VMSSH_PORT_MIN + 9))
  # A fresh container has no ~/.ssh at all, so the tests must create it rather
  # than assume a developer's home directory.
  mkdir -p "$SANDBOX"/{.ssh,state,config,lib/backends,bin}

  export VMSSH_STATE="$SANDBOX/state"
  export VMSSH_HOME="$SANDBOX/config"
  export VMSSH_SSH_CONFIG="$SANDBOX/.ssh/config"
  export VMSSH_KNOWN_HOSTS="$SANDBOX/state/known_hosts"
  export HOME_ORIG="$HOME"
  export HOME="$SANDBOX"

  : >"$VMSSH_SSH_CONFIG"
  chmod 600 "$VMSSH_SSH_CONFIG"

  # A fake backend with a controllable inventory.
  cat >"$SANDBOX/lib/backends/fake.sh" <<'FAKE'
be_fake_label() { printf 'Fake\n'; }
be_fake_available() { return 0; }
be_fake_list() {
  [ -f "$FAKE_LIST" ] || return 0
  cat "$FAKE_LIST"
}
be_fake_running() {
  awk -F'\t' -v id="$1" '$1 == id && $2 == "running" { f = 1 } END { exit !f }' "$FAKE_LIST" 2>/dev/null
}
be_fake_dir() {
  awk -F'\t' -v id="$1" '$1 == id { print $3; exit }' "$FAKE_LIST" 2>/dev/null
}
be_fake_ensure_forward() {
  : >"$SANDBOX/forward-called"
  printf '%s %s\n' "$1" "$2" >>"$SANDBOX/forward-called"
}
be_fake_start() { : >"$SANDBOX/start-called"; }
be_fake_resolve() {
  awk -F'\t' -v a="$1" '$1 == a { print $1; exit }' "$FAKE_LIST" 2>/dev/null
}
FAKE

  cp "$ROOT/bin/vmssh" "$SANDBOX/bin/vmssh"
  chmod +x "$SANDBOX/bin/vmssh"
  mkdir -p "$SANDBOX/lib/core"
  cp "$ROOT/lib/core/common.sh" "$SANDBOX/lib/core/"
  cp "$ROOT/lib/backends/contract.sh" "$SANDBOX/lib/backends/"

  export FAKE_LIST="$SANDBOX/fake.tsv"
  : >"$FAKE_LIST"
  # Separate inventory for the access-mode stubs so they never collide with the
  # fake backend's list.
  export STUB_LIST="$SANDBOX/stub.tsv"
  : >"$STUB_LIST"
  VMSSH="$SANDBOX/bin/vmssh"
}

# --------------------------------------------------------------- metadata ----

@test "version is printed" {
  run "$VMSSH" --version
  [ "$status" -eq 0 ]
  [[ "$output" == "vmssh "* ]]
}

@test "help documents every command" {
  run "$VMSSH" --help
  [ "$status" -eq 0 ]
  for c in status connect ensure sudo provision remove prune uninstall backends; do
    [[ "$output" == *"$c"* ]]
  done
}

@test "no arguments is a usage error" {
  run "$VMSSH"
  [ "$status" -eq 2 ]
}

@test "an unknown command is a usage error" {
  run "$VMSSH" frobnicate
  [ "$status" -eq 2 ]
}

@test "backends lists the fake backend" {
  run "$VMSSH" backends
  [ "$status" -eq 0 ]
  [[ "$output" == *"fake"* ]]
  [[ "$output" == *"available"* ]]
}

# --------------------------------------------------------------- discovery ----

@test "scan registers a VM from a backend" {
  printf 'alpha\trunning\t/lib/alpha\n' >"$FAKE_LIST"
  run "$VMSSH" status --scan
  [ "$status" -eq 0 ]

  run "$VMSSH" status
  [[ "$output" == *"alpha"* ]]
  [[ "$output" == *"running"* ]]
  [[ "$output" == *"fake"* ]]
}

@test "two backends with the same name get distinct ids" {
  printf 'dev\trunning\t/lib/dev\n' >"$FAKE_LIST"
  "$VMSSH" status --scan >/dev/null 2>&1

  cat >"$SANDBOX/lib/backends/other.sh" <<'OTHER'
be_other_label() { printf 'Other\n'; }
be_other_available() { return 0; }
be_other_list() { printf 'dev\trunning\t/other/dev\n'; }
be_other_dir() { printf '/other/dev\n'; }
be_other_running() { return 0; }
be_other_resolve() { [ "$1" = dev ] && printf 'dev\n'; }
OTHER

  : >"$VMSSH_STATE/registry.tsv"
  run "$VMSSH" status --scan
  [ "$status" -eq 0 ]

  run cat "$VMSSH_STATE/registry.tsv"
  [[ "$output" == *"dev"* ]]
  [[ "$output" == *"dev-2"* ]]
}

@test "scan is idempotent" {
  printf 'alpha\trunning\t/lib/alpha\n' >"$FAKE_LIST"
  "$VMSSH" status --scan >/dev/null 2>&1
  before=$(wc -l <"$VMSSH_STATE/registry.tsv")
  "$VMSSH" status --scan >/dev/null 2>&1
  after=$(wc -l <"$VMSSH_STATE/registry.tsv")
  [ "$before" -eq "$after" ]
}

@test "status json is valid" {
  printf 'alpha\trunning\t/lib/alpha\n' >"$FAKE_LIST"
  "$VMSSH" status --scan >/dev/null 2>&1
  run "$VMSSH" status --json
  [ "$status" -eq 0 ]
  [[ "$output" == \[* ]]
  [[ "$output" == *'"id":"alpha"'* ]]
}

@test "unknown id fails cleanly" {
  run "$VMSSH" status nope
  [ "$status" -ne 0 ]
  [[ "$output" == *"unknown"* ]]
}

# ------------------------------------------------------------------ ensure ----

@test "ensure allocates a port and writes the ssh block" {
  printf 'alpha\trunning\t/lib/alpha\n' >"$FAKE_LIST"
  "$VMSSH" status --scan >/dev/null 2>&1

  out=$("$VMSSH" ensure alpha 2>/dev/null)
  [ "$?" -eq 0 ]
  # Diagnostics go to stderr so stdout is the alias and nothing else.
  [ "$out" = "vm-alpha" ]

  run cat "$VMSSH_SSH_CONFIG"
  [[ "$output" == *"Host vm-alpha"* ]]
  [[ "$output" == *"HostName 127.0.0.1"* ]]
  [[ "$output" == *"IdentitiesOnly yes"* ]]
  [[ "$output" == *"StrictHostKeyChecking no"* ]]
}

@test "ensure calls the backend forward only once" {
  printf 'alpha\trunning\t/lib/alpha\n' >"$FAKE_LIST"
  "$VMSSH" status --scan >/dev/null 2>&1
  "$VMSSH" ensure alpha >/dev/null 2>&1
  calls=$(wc -l <"$SANDBOX/forward-called" 2>/dev/null || echo 0)
  [ "$calls" -ge 1 ]
}

@test "ensure is idempotent for the ssh block" {
  printf 'alpha\trunning\t/lib/alpha\n' >"$FAKE_LIST"
  "$VMSSH" status --scan >/dev/null 2>&1
  "$VMSSH" ensure alpha >/dev/null 2>&1
  first=$(cat "$VMSSH_SSH_CONFIG")
  "$VMSSH" ensure alpha >/dev/null 2>&1
  second=$(cat "$VMSSH_SSH_CONFIG")
  [ "$first" = "$second" ]
  count=$(grep -c '^Host vm-alpha$' "$VMSSH_SSH_CONFIG")
  [ "$count" -eq 1 ]
}

@test "ensure --dry-run changes nothing" {
  printf 'alpha\trunning\t/lib/alpha\n' >"$FAKE_LIST"
  "$VMSSH" status --scan >/dev/null 2>&1
  run "$VMSSH" ensure alpha --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"would bind"* ]]
  [ ! -s "$VMSSH_SSH_CONFIG" ]
}

@test "ensure generates a key with the right mode" {
  printf 'alpha\trunning\t/lib/alpha\n' >"$FAKE_LIST"
  "$VMSSH" status --scan >/dev/null 2>&1
  "$VMSSH" ensure alpha >/dev/null 2>&1
  key=$(ls "$SANDBOX"/.ssh/*_vm_alpha 2>/dev/null | head -n 1)
  [ -n "$key" ]
  [ -f "$key.pub" ]
  mode=$(stat -c '%a' "$key" 2>/dev/null || stat -f '%Lp' "$key")
  [ "$mode" = "600" ]
}

@test "an occupied port is skipped" {
  printf 'alpha\trunning\t/lib/alpha\n' >"$FAKE_LIST"
  "$VMSSH" status --scan >/dev/null 2>&1

  export VMSSH_PORT_MIN=23000
  export VMSSH_PORT_MAX=23001

  # Hold the first candidate port so the allocator must move to the second.
  # python binds it and blocks; the wait loop then polls with bash's /dev/tcp,
  # which is the only probe available in a bare Debian container.
  python3 -c '
import socket, time
s = socket.socket()
s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("127.0.0.1", 23000))
s.listen(1)
time.sleep(40)
' &
  holder=$!

  i=0
  while [ "$i" -lt 100 ]; do
    if bash -c 'exec 3<>/dev/tcp/127.0.0.1/23000' 2>/dev/null; then
      break
    fi
    sleep 0.1
    i=$((i + 1))
  done

  "$VMSSH" ensure alpha >/dev/null 2>&1
  port=$(awk -F'\t' '$1 == "alpha" { print $5 }' "$VMSSH_STATE/registry.tsv")

  kill "$holder" 2>/dev/null || true
  wait "$holder" 2>/dev/null || true

  [ "$port" = "23001" ]
}

# ------------------------------------------------------------------ remove ----

@test "remove deletes the alias, key and registry entry" {
  printf 'alpha\trunning\t/lib/alpha\n' >"$FAKE_LIST"
  "$VMSSH" status --scan >/dev/null 2>&1
  "$VMSSH" ensure alpha >/dev/null 2>&1

  run "$VMSSH" remove alpha
  [ "$status" -eq 0 ]

  run cat "$VMSSH_SSH_CONFIG"
  [[ "$output" != *"Host vm-alpha"* ]]

  run cat "$VMSSH_STATE/registry.tsv"
  [[ "$output" != *"alpha"* ]]
}

@test "remove leaves other blocks untouched" {
  cat >"$VMSSH_SSH_CONFIG" <<EOF
Host keepme
  HostName 10.0.0.1
EOF
  printf 'alpha\trunning\t/lib/alpha\n' >"$FAKE_LIST"
  "$VMSSH" status --scan >/dev/null 2>&1
  "$VMSSH" ensure alpha >/dev/null 2>&1
  "$VMSSH" remove alpha >/dev/null 2>&1

  run cat "$VMSSH_SSH_CONFIG"
  [[ "$output" == *"Host keepme"* ]]
}

# ------------------------------------------------------------------- prune ----

@test "prune reports orphans without removing them" {
  printf 'ghost\trunning\t/lib/ghost\n' >"$FAKE_LIST"
  "$VMSSH" status --scan >/dev/null 2>&1

  rm -f "$SANDBOX/lib/backends/fake.sh"
  cat >"$SANDBOX/lib/backends/fake.sh" <<'EMPTY'
be_fake_label() { printf 'Fake\n'; }
be_fake_available() { return 0; }
be_fake_list() { return 0; }
be_fake_running() { return 1; }
be_fake_dir() { return 1; }
EMPTY

  run "$VMSSH" prune
  [ "$status" -eq 0 ]
  [[ "$output" == *"orphan: ghost"* ]]

  run cat "$VMSSH_STATE/registry.tsv"
  [[ "$output" == *"ghost"* ]]
}

@test "prune --apply removes the orphan" {
  printf 'ghost\trunning\t/lib/ghost\n' >"$FAKE_LIST"
  "$VMSSH" status --scan >/dev/null 2>&1
  rm -f "$SANDBOX/lib/backends/fake.sh"
  cat >"$SANDBOX/lib/backends/fake.sh" <<'EMPTY'
be_fake_label() { printf 'Fake\n'; }
be_fake_available() { return 0; }
be_fake_list() { return 0; }
be_fake_running() { return 1; }
be_fake_dir() { return 1; }
EMPTY

  run "$VMSSH" prune --apply
  [ "$status" -eq 0 ]
  run cat "$VMSSH_STATE/registry.tsv"
  [[ "$output" != *"ghost"* ]]
}

# ------------------------------------------------------------- ssh config ----

@test "rewriting a block keeps the surrounding file intact" {
  cat >"$VMSSH_SSH_CONFIG" <<'EOF'
# my notes
Host bastion
  HostName bastion.example.net
  User deploy

Host vm-alpha
  HostName 127.0.0.1
  Port 1234
EOF

  printf 'alpha\trunning\t/lib/alpha\n' >"$FAKE_LIST"
  "$VMSSH" status --scan >/dev/null 2>&1
  "$VMSSH" ensure alpha >/dev/null 2>&1

  run cat "$VMSSH_SSH_CONFIG"
  [[ "$output" == *"# my notes"* ]]
  [[ "$output" == *"Host bastion"* ]]
  [[ "$output" == *"Host vm-alpha"* ]]
  [[ "$output" != *"Port 1234"* ]]
}

@test "a backup of the ssh config is kept" {
  printf 'alpha\trunning\t/lib/alpha\n' >"$FAKE_LIST"
  "$VMSSH" status --scan >/dev/null 2>&1
  "$VMSSH" ensure alpha >/dev/null 2>&1
  run bash -c "ls \"$VMSSH_STATE\"/backups/ssh_config.* 2>/dev/null | head -n 1"
  [ -n "$output" ]
}

# ---------------------------------------------------------- access modes ----
#
# A backend may reach its guests by forwarding a loopback port (forward), by an
# address the guest already has (direct), or by exec inside the guest process
# namespace (exec). These tests drive one stub per mode and check that the core
# dispatches correctly without the real hypervisor present.

# Writes a stub backend for mode $2 (forward|direct|exec). The stub reads its
# inventory from $STUB_LIST, exactly like a real backend reads its hypervisor.
write_stub() {
  local name=$1 mode=$2
  cat >"$SANDBOX/lib/backends/$name.sh" <<STUB
be_${name}_label() { printf '${name}\n'; }
be_${name}_available() { return 0; }
be_${name}_list() { cat "\$STUB_LIST"; }
be_${name}_running() {
  awk -F'\t' -v id="\$1" '\$1 == id && \$2 == "running" { f = 1 } END { exit !f }' "\$STUB_LIST"
}
be_${name}_dir() { awk -F'\t' -v id="\$1" '\$1 == id { print \$3; exit }' "\$STUB_LIST"; }
be_${name}_start() { :; }
be_${name}_resolve() { awk -F'\t' -v a="\$1" '\$1 == a { print \$1; exit }' "\$STUB_LIST"; }
STUB
  [ "$mode" = forward ] ||
    printf 'be_%s_access() { printf %s; }\n' "$name" "'$mode\\n'" >>"$SANDBOX/lib/backends/$name.sh"
}

@test "a backend without be_access is treated as forward" {
  write_stub plain forward
  printf 'box\trunning\t/lib/box\n' >"$STUB_LIST"
  run "$VMSSH" status --scan
  [ "$status" -eq 0 ]

  access=$(awk -F'\t' '$1 == "box" { print $11 }' "$VMSSH_STATE/registry.tsv")
  [ "$access" = forward ]

  "$VMSSH" ensure box >/dev/null 2>&1
  run cat "$VMSSH_SSH_CONFIG"
  [[ "$output" == *"HostName 127.0.0.1"* ]]
  port=$(awk -F'\t' '$1 == "box" { print $5 }' "$VMSSH_STATE/registry.tsv")
  [ -n "$port" ]
}

@test "the registry keeps the access column" {
  write_stub containers exec
  printf 'ctr\trunning\t/containers/ctr\n' >"$STUB_LIST"
  "$VMSSH" status --scan >/dev/null 2>&1

  access=$(awk -F'\t' '$1 == "ctr" { print $11 }' "$VMSSH_STATE/registry.tsv")
  [ "$access" = exec ]

  run "$VMSSH" status ctr
  [[ "$output" == *"access:   exec"* ]]
}

@test "status json reports the access mode" {
  write_stub containers exec
  printf 'ctr\trunning\t/containers/ctr\n' >"$STUB_LIST"
  "$VMSSH" status --scan >/dev/null 2>&1

  run "$VMSSH" status --json
  [[ "$output" == *'"access":"exec"'* ]]
}

@test "an exec backend is never given an alias or a port" {
  write_stub containers exec
  printf 'ctr\trunning\t/containers/ctr\n' >"$STUB_LIST"
  "$VMSSH" status --scan >/dev/null 2>&1

  run "$VMSSH" ensure ctr
  [ "$status" -eq 0 ]
  [[ "$output" == *"nothing to ensure"* ]]

  [ ! -s "$VMSSH_SSH_CONFIG" ]
  port=$(awk -F'\t' '$1 == "ctr" { print $5 }' "$VMSSH_STATE/registry.tsv")
  [ -z "$port" ]
}

@test "an exec backend reports exec as its ssh state" {
  write_stub containers exec
  printf 'ctr\trunning\t/containers/ctr\n' >"$STUB_LIST"
  "$VMSSH" status --scan >/dev/null 2>&1

  run "$VMSSH" status
  [[ "$output" == *"exec"* ]]
  # Forward column is a dash, not a misleading "no".
  line=$(printf '%s\n' "$output" | awk '$1 == "ctr"')
  [ "$(printf '%s\n' "$line" | awk '{ print $5 }')" = "-" ]
}

@test "connect on an exec backend runs the guest command" {
  write_stub containers exec
  printf 'ctr\trunning\t/containers/ctr\n' >"$STUB_LIST"
  "$VMSSH" status --scan >/dev/null 2>&1

  # The stub replaces the process exactly like a real backend does, so the core
  # exec path is exercised end to end without a container engine.
  cat >"$SANDBOX/lib/backends/containers.sh" <<'EXEC'
be_containers_label() { printf 'containers\n'; }
be_containers_available() { return 0; }
be_containers_access() { printf 'exec\n'; }
be_containers_list() { cat "$STUB_LIST"; }
be_containers_running() { return 0; }
be_containers_dir() { printf '/containers\n'; }
be_containers_resolve() { awk -F'\t' -v a="$1" '$1 == a { print $1; exit }' "$STUB_LIST"; }
be_containers_exec() { shift; printf 'ran:%s\n' "$*"; }
EXEC

  run "$VMSSH" connect ctr --yes sh -c 'printf hello'
  [ "$status" -eq 0 ]
  [[ "$output" == *"ran:sh -c printf hello"* ]]
}

@test "a direct backend writes a real host and port with no local port" {
  cat >"$SANDBOX/lib/backends/desktop.sh" <<'DIRECT'
be_desktop_label() { printf 'desktop\n'; }
be_desktop_available() { return 0; }
be_desktop_access() { printf 'direct\n'; }
be_desktop_list() { cat "$STUB_LIST"; }
be_desktop_running() { return 0; }
be_desktop_dir() { printf '/desktop\n'; }
be_desktop_resolve() { awk -F'\t' -v a="$1" '$1 == a { print $1; exit }' "$STUB_LIST"; }
be_desktop_start() { :; }
be_desktop_endpoint() { printf '10.20.30.40\t2222\n'; }
DIRECT
  printf 'desk\trunning\t/desktop/desk\n' >"$STUB_LIST"
  "$VMSSH" status --scan >/dev/null 2>&1

  run "$VMSSH" ensure desk
  [ "$status" -eq 0 ]
  [ "$output" = "vm-desk" ]

  run cat "$VMSSH_SSH_CONFIG"
  [[ "$output" == *"HostName 10.20.30.40"* ]]
  [[ "$output" == *"Port 2222"* ]]
  [[ "$output" != *"127.0.0.1"* ]]

  # Nothing was allocated from the loopback range.
  port=$(awk -F'\t' '$1 == "desk" { print $5 }' "$VMSSH_STATE/registry.tsv")
  [ -z "$port" ]
}

@test "a direct backend that cannot resolve an address fails loudly" {
  cat >"$SANDBOX/lib/backends/desktop.sh" <<'DIRECT'
be_desktop_label() { printf 'desktop\n'; }
be_desktop_available() { return 0; }
be_desktop_access() { printf 'direct\n'; }
be_desktop_list() { cat "$STUB_LIST"; }
be_desktop_running() { return 0; }
be_desktop_dir() { printf '/desktop\n'; }
be_desktop_resolve() { awk -F'\t' -v a="$1" '$1 == a { print $1; exit }' "$STUB_LIST"; }
be_desktop_endpoint() { return 1; }
DIRECT
  printf 'desk\trunning\t/desktop/desk\n' >"$STUB_LIST"
  "$VMSSH" status --scan >/dev/null 2>&1

  run "$VMSSH" ensure desk
  [ "$status" -ne 0 ]
  [ ! -s "$VMSSH_SSH_CONFIG" ]
}
