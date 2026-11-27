#!/bin/sh
# Build a demo environment with fictional backends so screenshots never show a
# real machine. Prints the exports the caller needs.
#
#   eval "$(docs/make-demo.sh)"
#   vmssh status --scan
#
set -eu

DIR=${1:-${TMPDIR:-/tmp}/vmssh-demo}
rm -rf "$DIR"
mkdir -p "$DIR/state" "$DIR/config" "$DIR/.ssh" "$DIR/lib/backends" "$DIR/lib/core" "$DIR/bin"

ROOT=$(cd "$(dirname "$0")/.." && pwd)
cp "$ROOT/bin/vmssh" "$DIR/bin/vmssh"
chmod +x "$DIR/bin/vmssh"
cp "$ROOT/lib/core/common.sh" "$DIR/lib/core/"
cp "$ROOT/lib/backends/contract.sh" "$DIR/lib/backends/"

# Two fake hypervisors: a "vm-curator" library and libvirt. Both are stubs that
# read a table, which is exactly the same contract the real backends implement.
cat >"$DIR/lib/backends/curator.sh" <<'EOF'
be_curator_label() { printf 'vm-curator\n'; }
be_curator_available() { return 0; }
be_curator_list() { printf '%s\n' "$(cat "$DEMO_CURATOR" 2>/dev/null)"; }
be_curator_running() { awk -F'\t' -v id="$1" '$1 == id && $2 == "running" { f = 1 } END { exit !f }' "$DEMO_CURATOR"; }
be_curator_dir() { awk -F'\t' -v id="$1" '$1 == id { print $3; exit }' "$DEMO_CURATOR"; }
be_curator_ensure_forward() {
  # A real backend binds the port. The demo does the same so the allocator sees
  # it as taken on the next call, which is what makes the screenshot honest.
  python3 -c "
import socket, sys, time, os
p = int(sys.argv[1])
s = socket.socket()
s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind((\"127.0.0.1\", p))
s.listen(1)
open(os.environ[\"DEMO_DIR\"] + \"/fwd-\" + str(p), \"w\").close()
time.sleep(3600)
" "$2" >/dev/null 2>&1 9>&- &
  sleep 0.5
}
be_curator_start() { :; }
be_curator_resolve() { awk -F'\t' -v a="$1" '$1 == a { print $1; exit }' "$DEMO_CURATOR"; }
EOF

cat >"$DIR/lib/backends/libvirt.sh" <<'EOF'
be_libvirt_label() { printf 'libvirt (QEMU)\n'; }
be_libvirt_available() { return 0; }
be_libvirt_list() { printf '%s\n' "$(cat "$DEMO_LIBVIRT" 2>/dev/null)"; }
be_libvirt_running() { awk -F'\t' -v id="$1" '$1 == id && $2 == "running" { f = 1 } END { exit !f }' "$DEMO_LIBVIRT"; }
be_libvirt_dir() { awk -F'\t' -v id="$1" '$1 == id { print $3; exit }' "$DEMO_LIBVIRT"; }
be_libvirt_ensure_forward() {
  python3 -c "
import socket, sys, time, os
p = int(sys.argv[1])
s = socket.socket()
s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind((\"127.0.0.1\", p))
s.listen(1)
open(os.environ[\"DEMO_DIR\"] + \"/fwd-\" + str(p), \"w\").close()
time.sleep(3600)
" "$2" >/dev/null 2>&1 9>&- &
  sleep 0.5
}
be_libvirt_start() { :; }
be_libvirt_resolve() { awk -F'\t' -v a="$1" '$1 == a { print $1; exit }' "$DEMO_LIBVIRT"; }
EOF

cat >"$DIR/curator.tsv" <<'EOF'
debian-lab	running	/home/user/vms/debian-lab
kali-lab	stopped	/home/user/vms/kali-lab
alpine-test	stopped	/home/user/vms/alpine-test
EOF

cat >"$DIR/libvirt.tsv" <<'EOF'
ubuntu-dev	running	/var/lib/libvirt/images/ubuntu-dev
windows-11	stopped	/var/lib/libvirt/images/windows-11
debian-lab	running	/var/lib/libvirt/images/debian-lab
EOF

printf 'export VMSSH_STATE=%s\n' "$DIR/state"
printf 'export VMSSH_HOME=%s\n' "$DIR/config"
printf 'export VMSSH_SSH_CONFIG=%s\n' "$DIR/.ssh/config"
printf 'export VMSSH_KNOWN_HOSTS=%s\n' "$DIR/state/known_hosts"
printf 'export DEMO_CURATOR=%s\n' "$DIR/curator.tsv"
printf 'export DEMO_LIBVIRT=%s\n' "$DIR/libvirt.tsv"
printf 'export DEMO_BIN=%s\n' "$DIR/bin/vmssh"

# A container backend (exec) and a desktop VM backend (direct), so the
# screenshot shows all three access modes side by side.
cat >"$DIR/lib/backends/docker.sh" <<'DOCKER'
be_docker_label() { printf 'Docker\n'; }
be_docker_available() { return 0; }
be_docker_access() { printf 'exec\n'; }
be_docker_list() { printf '%s\n' "$(cat "$DEMO_DOCKER" 2>/dev/null)"; }
be_docker_running() { awk -F'\t' -v id="$1" '$1 == id && $2 == "running" { f = 1 } END { exit !f }' "$DEMO_DOCKER"; }
be_docker_dir() { printf 'docker\n'; }
be_docker_exec() { printf 'exec-in-container:%s\n' "$1"; }
be_docker_start() { :; }
be_docker_resolve() { awk -F'\t' -v a="$1" '$1 == a { print $1; exit }' "$DEMO_DOCKER"; }
DOCKER

cat >"$DIR/lib/backends/vmware.sh" <<'VMWARE'
be_vmware_label() { printf 'VMware Workstation/Fusion\n'; }
be_vmware_available() { return 0; }
be_vmware_access() { printf 'direct\n'; }
be_vmware_list() { printf '%s\n' "$(cat "$DEMO_VMWARE" 2>/dev/null)"; }
be_vmware_running() { awk -F'\t' -v id="$1" '$1 == id && $2 == "running" { f = 1 } END { exit !f }' "$DEMO_VMWARE"; }
be_vmware_dir() { awk -F'\t' -v id="$1" '$1 == id { print $3; exit }' "$DEMO_VMWARE"; }
be_vmware_endpoint() { awk -F'\t' -v id="$1" '$1 == id { print $4"\t22"; exit }' "$DEMO_VMWARE"; }
be_vmware_start() { :; }
be_vmware_resolve() { awk -F'\t' -v a="$1" '$1 == a { print $1; exit }' "$DEMO_VMWARE"; }
VMWARE

cat >"$DIR/docker.tsv" <<'EOF'
api-gateway	running	docker
postgres-dev	running	docker
EOF

cat >"$DIR/vmware.tsv" <<'EOF'
win11-lab	running	/home/user/vmware/win11-lab	192.168.56.21
mac-lab	stopped	/home/user/vmware/mac-lab	192.168.56.22
EOF

printf 'export DEMO_DOCKER=%s\n' "$DIR/docker.tsv"
printf 'export DEMO_VMWARE=%s\n' "$DIR/vmware.tsv"
printf 'export DEMO_DIR=%s\n' "$DIR"
