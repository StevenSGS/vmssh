# vmssh backend: Docker containers
#
# A container has no sshd by design; the only way in is exec. Listing asks the
# daemon for every container, running or not, so a stopped one is still visible
# and can be started by vmssh connect.

be_docker_label() { printf '%s\n' 'Docker'; }

be_docker_available() {
  command -v docker >/dev/null 2>&1 || return 1
  # The binary can be installed while the daemon is not running or the user is
  # not in the docker group. Both cases make every later call fail, so probe.
  docker info >/dev/null 2>&1
}

be_docker_access() { printf '%s\n' 'exec'; }

docker_run() {
  docker "$@" 2>/dev/null
}

be_docker_list() {
  local name state
  while IFS=$'\t' read -r name state; do
    [ -n "$name" ] || continue
    case "$state" in
      running) state=running ;;
      *) state=stopped ;;
    esac
    printf '%s\t%s\t%s\n' "$name" "$state" "docker"
  done < <(docker_run ps -a --format '{{.Names}}\t{{.State}}')
}

be_docker_running() {
  local id=$1 state
  state=$(docker_run inspect -f '{{.State.Running}}' "$id")
  [ "$state" = true ]
}

be_docker_dir() { printf '%s\n' 'docker'; }

be_docker_start() {
  local id=$1
  docker start "$id" >/dev/null 2>&1
}

# -i keeps stdin attached so a pipe works; -t is only requested when the caller
# has a terminal, because "docker exec -t" without one fails outright.
be_docker_exec() {
  local id=$1
  shift
  [ "$#" -gt 0 ] || set -- sh
  if [ -t 0 ] && [ -t 1 ]; then
    exec docker exec -it "$id" "$@"
  fi
  exec docker exec -i "$id" "$@"
}

be_docker_resolve() {
  local alias=$1
  be_docker_list | awk -F'\t' -v a="$alias" '$1 == a { print $1; exit }'
}
