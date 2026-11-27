# vmssh backend: VMware Workstation / Fusion
#
# A desktop VM has its own address on the host network, so there is nothing to
# forward: the alias points at the guest IP that vmrun reports. That address
# only exists once VMware Tools is up inside the guest, which is why resolving
# it waits.

VMWARE_ROOTS="${VMWARE_ROOTS:-$HOME/.vmware:$HOME/Virtual Machines:$HOME/Documents/Virtual Machines}"

be_vmware_label() { printf '%s\n' 'VMware Workstation/Fusion'; }

be_vmware_available() {
  command -v vmrun >/dev/null 2>&1
}

be_vmware_access() { printf '%s\n' 'direct'; }

vmware_roots() {
  printf '%s\n' "$VMWARE_ROOTS" | tr ':' '\n'
}

vmware_run() {
  vmrun -T ws "$@" 2>/dev/null
}

# Finding a .vmx costs a directory walk, and both listing and endpoint
# resolution need it. The walk is shallow and bounded on purpose: a userspace
# VM lives a few levels below its root, not anywhere on disk.
vmware_index() {
  local root
  for root in $(vmware_roots); do
    [ -d "$root" ] || continue
    find "$root" -maxdepth 4 -name '*.vmx' -type f 2>/dev/null
  done
}

vmware_vmx() {
  local id=$1 path
  vmware_index | while IFS= read -r path; do
    [ "$(basename "$path" .vmx)" = "$id" ] || continue
    printf '%s\n' "$path"
    break
  done
}

be_vmware_list() {
  local running path id
  running=$(
    vmware_run list | sed -n '/^Total running VMs/,$p' | sed -n '2,$p'
  )
  vmware_index | while IFS= read -r path; do
    [ -n "$path" ] || continue
    id=$(basename "$path" .vmx)
    if printf '%s\n' "$running" | grep -qxF "$path"; then
      printf '%s\trunning\t%s\n' "$id" "$(dirname "$path")"
    else
      printf '%s\tstopped\t%s\n' "$id" "$(dirname "$path")"
    fi
  done
}

be_vmware_running() {
  local id=$1 path
  path=$(vmware_vmx "$id") || return 1
  [ -n "$path" ] || return 1
  vmware_run list | sed -n '/^Total running VMs/,$p' | sed -n '2,$p' |
    grep -qxF "$path"
}

be_vmware_dir() {
  local id=$1 path
  path=$(vmware_vmx "$id") || return 1
  [ -n "$path" ] || return 1
  dirname "$path"
}

be_vmware_start() {
  local id=$1 path
  path=$(vmware_vmx "$id")
  [ -n "$path" ] || return 1
  vmware_run start "$path" nogui >/dev/null
}

# vmrun answers nothing until the guest reports an address, hence -wait. Without
# VMware Tools inside the guest this never succeeds, and an empty HostName would
# silently point the alias at a name that does not resolve.
be_vmware_endpoint() {
  local id=$1 path ip
  path=$(vmware_vmx "$id")
  [ -n "$path" ] || { warn "vmware: no .vmx for $id"; return 1; }
  ip=$(vmware_run getGuestIPAddress "$path" -wait)
  [ -n "$ip" ] || { warn "vmware: $id reported no address; is VMware Tools installed?"; return 1; }
  printf '%s\t22\n' "$ip"
}

be_vmware_resolve() {
  local alias=$1
  be_vmware_list | awk -F'\t' -v a="$alias" '$1 == a { print $1; exit }'
}
