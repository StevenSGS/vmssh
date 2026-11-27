# vmssh backend: VirtualBox
#
# VBoxManage has an honest forwarding API: natnetwork/nat pf rules can be added
# to a running VM without a restart, and listing them is exact. No QMP, no
# guessing.

be_vbox_label() { printf '%s\n' 'VirtualBox'; }

be_vbox_available() {
  command -v VBoxManage >/dev/null 2>&1
}

vbox_run() {
  VBoxManage "$@" 2>/dev/null
}

be_vbox_list() {
  local name state dir
  while IFS= read -r line; do
    name=$(printf '%s' "$line" | sed -n 's/^"\(.*\)"$/\1/p')
    [ -n "$name" ] || continue
    state=$(vbox_run showvminfo "$name" --machinereadable |
      sed -n 's/^VMState="\(.*\)"$/\1/p')
    case "$state" in
      running) state=running ;;
      *) state=stopped ;;
    esac
    dir=$(vbox_run showvminfo "$name" --machinereadable |
      sed -n 's/^CfgFile="\(.*\)"$/\1/p')
    if [ -n "$dir" ]; then
      dir=$(dirname "$dir")
    else
      dir="VirtualBox"
    fi
    printf '%s\t%s\t%s\n' "$name" "$state" "$dir"
  done < <(vbox_run list vms | sed -n 's/^"\(.*\)" .*$/"\1"/p')
}

be_vbox_running() {
  local id=$1 state
  state=$(vbox_run showvminfo "$id" --machinereadable | sed -n 's/^VMState="\(.*\)"$/\1/p')
  [ "$state" = running ]
}

be_vbox_dir() {
  local id=$1 cfg
  cfg=$(vbox_run showvminfo "$id" --machinereadable | sed -n 's/^CfgFile="\(.*\)"$/\1/p')
  [ -n "$cfg" ] || return 1
  dirname "$cfg"
}

be_vbox_ensure_forward() {
  local id=$1 port=$2 rule
  rule="vmssh-ssh"

  # Delete first, then add: that makes a repeated call converge instead of
  # failing on "rule already exists".
  vbox_run controlvm "$id" natpf1 delete "$rule" >/dev/null 2>&1 || true
  vbox_run controlvm "$id" natpf1 \
    "tcp:127.0.0.1:$port,,127.0.0.1:22" >/dev/null 2>&1 ||
    vbox_run modifyvm "$id" --natpf1 \
      "tcp:127.0.0.1:$port,,127.0.0.1:22" >/dev/null 2>&1 ||
    return 1
}

be_vbox_start() {
  local id=$1
  VBoxManage startvm "$id" --type headless >/dev/null 2>&1
}

be_vbox_resolve() {
  local alias=$1
  be_vbox_list | awk -F'\t' -v a="$alias" '$1 == a { print $1; exit }'
}
