# vmssh backend contract
#
# A backend is one file in lib/backends/<name>.sh. It describes how to find and
# talk to VMs belonging to one hypervisor. Every backend implements the same
# functions with the same signatures, and the core never knows which one it is
# calling.
#
# Required functions
# -----------------
#
#   be_<name>_label
#       Print a short human name, e.g. "QEMU (manual)".
#
#   be_<name>_available
#       Return 0 when this hypervisor exists on this machine. Used to skip
#       backends before doing any work, so a machine without VirtualBox does not
#       pay for probing it.
#
#   be_<name>_list
#       Print one VM per line as "id<TAB>state<TAB>library" where state is
#       running or stopped and library is the directory that owns the VM.
#
#   be_<name>_running <id>
#       Return 0 when the VM is running.
#
#   be_<name>_dir <id>
#       Print the VM directory. Core uses it for diagnostics only.
#
#   be_<name>_ensure_forward <id> <port>
#       Make the VM publish guest port 22 on host loopback <port>, idempotently.
#       A second call with the same arguments must be a no-op.
#
#   be_<name>_start <id>
#       Start the VM if it is stopped. No-op when already running.
#
# Optional functions (defaults live in core)
# -----------------------------------------
#
#   be_<name>_access
#       Print the access mode: forward, direct or exec. Absent means forward,
#       which is what every backend did before modes existed.
#
#   be_<name>_endpoint <id>
#       Required for direct mode. Print "HOST<TAB>PORT" — the real address of
#       the guest. No forwarding is involved.
#
#   be_<name>_exec <id> [args...]
#       Required for exec mode. Run args (default: a shell) inside the guest,
#       replacing the current process. Reads and writes the terminal directly.
#
#   be_<name>_resolve <alias>
#       Turn a user-supplied name into this backend's id, printing nothing and
#       returning non-zero when unknown.
#
#   be_<name>_netdev <id>
#       Print the ssh netdev/user-network name, for backends whose forwarding
#       tools need it.
#
#   be_<name>_hmp <id> <command>
#       Run a QEMU monitor command, for backends that expose one.
#
# Write nothing to stdout except the documented output. Diagnostics go to stderr
# through warn(), so command substitution stays clean.

# Load every backend once. Sourcing is safe because backends only define
# functions.
load_backends() {
  local f
  for f in "$VMSSH_LIB/backends"/*.sh; do
    [ -f "$f" ] || continue
    case "$f" in
      */contract.sh) continue ;;
    esac
    # shellcheck source=/dev/null
    . "$f"
  done
}

# Call be_<backend>_<action> with the remaining arguments. Dies with a clear
# message when a backend forgot to implement something, which is far better
# than silently doing nothing.
be_call() {
  local backend=$1 action=$2
  shift 2
  local fn="be_${backend}_${action}"
  if ! command -v "$fn" >/dev/null 2>&1; then
    die "backend '$backend' does not implement $action"
  fi
  "$fn" "$@"
}

# True when the backend declares itself available on this machine.
be_available() {
  local backend=$1 fn="be_${1}_available"
  command -v "$fn" >/dev/null 2>&1 || return 1
  "$fn"
}

# How the core reaches this backend's guests. A backend that predates access
# modes has no be_*_access, and those are all forwarded, so that is the default.
be_access() {
  local backend=$1 fn="be_${1}_access" mode
  if ! command -v "$fn" >/dev/null 2>&1; then
    printf 'forward\n'
    return 0
  fi
  mode=$("$fn" 2>/dev/null)
  case "$mode" in
    forward|direct|exec) printf '%s\n' "$mode" ;;
    *)
      warn "$backend declares an unknown access mode '$mode'; assuming forward"
      printf 'forward\n'
      ;;
  esac
}
