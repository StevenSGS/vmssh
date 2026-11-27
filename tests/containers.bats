#!/usr/bin/env bats
# End-to-end tests against a real container engine. These are the only tests in
# the suite that touch a live backend: they prove that discovery, status and a
# non-interactive exec work against docker or podman, not just against a stub.
#
# The container is created with no network and no published ports on purpose:
# exec is the access mode under test, and a test that needs a listening socket
# would fail for reasons that have nothing to do with vmssh.

setup() {
  ROOT="$BATS_TEST_DIRNAME/.."
  unset DOCKER_HOST

  ENGINE=""
  if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
    ENGINE=docker
  elif command -v podman >/dev/null 2>&1 && podman info >/dev/null 2>&1; then
    ENGINE=podman
  fi
  [ -n "$ENGINE" ] || skip "no usable docker or podman"

  CTN="vmssh-test-$$-$BATS_TEST_NUMBER"
  "$ENGINE" rm -f "$CTN" >/dev/null 2>&1 || true
  # No --rm: one test stops the container and expects to find it again, and an
  # auto-removed container would vanish instead of showing as stopped. The
  # teardown always deletes it.
  "$ENGINE" run -d --name "$CTN" --network none alpine:latest sleep 300 >/dev/null

  export SANDBOX="$BATS_TEST_TMPDIR"
  mkdir -p "$SANDBOX"/{.ssh,state,config,bin}
  export VMSSH_STATE="$SANDBOX/state"
  export VMSSH_HOME="$SANDBOX/config"
  export VMSSH_SSH_CONFIG="$SANDBOX/.ssh/config"
  export VMSSH_KNOWN_HOSTS="$SANDBOX/state/known_hosts"
  export HOME_ORIG="$HOME"
  export HOME="$SANDBOX"
  : >"$VMSSH_SSH_CONFIG"

  cp "$ROOT/bin/vmssh" "$SANDBOX/bin/vmssh"
  chmod +x "$SANDBOX/bin/vmssh"
  mkdir -p "$SANDBOX/lib/core"
  cp "$ROOT/lib/core/"*.sh "$SANDBOX/lib/core/"
  cp -r "$ROOT/lib/backends" "$SANDBOX/lib/"
  VMSSH="$SANDBOX/bin/vmssh"
}

teardown() {
  [ -n "${ENGINE:-}" ] || return 0
  [ -n "${CTN:-}" ] || return 0
  "$ENGINE" rm -f "$CTN" >/dev/null 2>&1 || true
}

@test "scan registers a running container" {
  run "$VMSSH" status --scan
  [ "$status" -eq 0 ]

  run "$VMSSH" status
  [ "$status" -eq 0 ]
  [[ "$output" == *"$CTN"* ]]
  [[ "$output" == *"exec"* ]]

  backend=$(awk -F'\t' -v id="$CTN" '$1 == id { print $2 }' "$VMSSH_STATE/registry.tsv")
  [ "$backend" = "$ENGINE" ]
}

@test "the container is registered in exec mode with no port" {
  "$VMSSH" status --scan >/dev/null 2>&1

  access=$(awk -F'\t' -v id="$CTN" '$1 == id { print $11 }' "$VMSSH_STATE/registry.tsv")
  port=$(awk -F'\t' -v id="$CTN" '$1 == id { print $5 }' "$VMSSH_STATE/registry.tsv")
  [ "$access" = exec ]
  [ -z "$port" ]
}

@test "connect does not hang and runs a command in the container" {
  "$VMSSH" status --scan >/dev/null 2>&1

  # Non-interactive on purpose: an interactive attach would block in CI. The
  # timeout is the assertion — a hang fails instead of stalling the suite.
  run timeout 30 "$VMSSH" connect "$CTN" --yes sh -c true
  [ "$status" -eq 0 ]
  [ ! -s "$VMSSH_SSH_CONFIG" ]
}

@test "connect returns the guest command's exit status" {
  "$VMSSH" status --scan >/dev/null 2>&1

  run timeout 30 "$VMSSH" connect "$CTN" --yes sh -c 'exit 7'
  [ "$status" -eq 7 ]
}

@test "a stopped container is registered and restarts on connect" {
  "$VMSSH" status --scan >/dev/null 2>&1
  "$ENGINE" stop "$CTN" >/dev/null

  run "$VMSSH" status "$CTN"
  [ "$status" -eq 0 ]
  [[ "$output" == *"stopped"* ]]

  run timeout 60 "$VMSSH" connect "$CTN" --yes sh -c true
  [ "$status" -eq 0 ]
  state=$("$ENGINE" inspect -f '{{.State.Running}}' "$CTN")
  [ "$state" = true ]
}
