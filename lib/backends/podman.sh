# vmssh backend: Podman containers
#
# Same shape as docker, rootless by default. Container names collide freely
# with docker ones, and the core already resolves that with an id suffix.

be_podman_label() { printf '%s\n' 'Podman'; }

be_podman_available() {
  command -v podman >/dev/null 2>&1 || return 1
  podman info >/dev/null 2>&1
}

be_podman_access() { printf '%s\n' 'exec'; }

podman_run() {
  podman "$@" 2>/dev/null
}

be_podman_list() {
  local name state
  while IFS=$'\t' read -r name state; do
    [ -n "$name" ] || continue
    case "$state" in
      running) state=running ;;
      *) state=stopped ;;
    esac
    printf '%s\t%s\t%s\n' "$name" "$state" "podman"
  done < <(podman_run ps -a --format '{{.Names}}\t{{.State}}')
}

be_podman_running() {
  local id=$1 state
  state=$(podman_run inspect -f '{{.State.Running}}' "$id")
  [ "$state" = true ]
}

be_podman_dir() { printf '%s\n' 'podman'; }

be_podman_start() {
  local id=$1
  podman start "$id" >/dev/null 2>&1
}

be_podman_exec() {
  local id=$1
  shift
  [ "$#" -gt 0 ] || set -- sh
  if [ -t 0 ] && [ -t 1 ]; then
    exec podman exec -it "$id" "$@"
  fi
  exec podman exec -i "$id" "$@"
}

be_podman_resolve() {
  local alias=$1
  be_podman_list | awk -F'\t' -v a="$alias" '$1 == a { print $1; exit }'
}
