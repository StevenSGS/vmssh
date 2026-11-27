# vmssh backend: Hyper-V
#
# Windows guests on Hyper-V get an address from the virtual switch, so the
# alias points straight at it. Everything is done through PowerShell because
# there is no plain CLI for Hyper-V.

be_hyperv_label() { printf '%s\n' 'Hyper-V'; }

be_hyperv_available() {
  command -v powershell >/dev/null 2>&1 || command -v pwsh >/dev/null 2>&1
}

be_hyperv_access() { printf '%s\n' 'direct'; }

hyperv_ps() {
  if command -v powershell >/dev/null 2>&1; then
    powershell -NoProfile -NonInteractive -Command "$1" 2>/dev/null
  else
    pwsh -NoProfile -NonInteractive -Command "$1" 2>/dev/null
  fi
}

# State comes back as the Hyper-V enum name ("Running", "Off"). Matching on the
# prefix keeps "OffCritical" where it belongs, on the stopped side.
be_hyperv_list() {
  local name state
  while IFS='|' read -r name state; do
    name=$(printf '%s' "$name" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
    [ -n "$name" ] || continue
    case "$state" in
      Running*) state=running ;;
      *) state=stopped ;;
    esac
    printf '%s\t%s\t%s\n' "$name" "$state" "hyperv"
  done < <(hyperv_ps "Get-VM | ForEach-Object { \"\$(\$_.Name)|\$(\$_.State)\" }")
}

be_hyperv_running() {
  local id=$1 state
  state=$(hyperv_ps "(Get-VM -Name '$id').State")
  case "$state" in
    Running*) return 0 ;;
  esac
  return 1
}

be_hyperv_dir() { printf '%s\n' 'hyperv'; }

be_hyperv_start() {
  local id=$1
  hyperv_ps "Start-VM -Name '$id'" >/dev/null
}

# A guest has several addresses (v4, v6, link-local). The first IPv4 without a
# scope suffix is the one ssh can use; link-local and IPv6 would only make the
# alias fail at connect time.
be_hyperv_endpoint() {
  local id=$1 ip
  ip=$(hyperv_ps "(Get-VMNetworkAdapter -VMName '$id').IPAddresses | Where-Object { \$_ -match '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+\$' } | Select-Object -First 1")
  ip=$(printf '%s' "$ip" | tr -d '\r' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
  [ -n "$ip" ] || { warn "hyperv: $id has no IPv4 address; is the guest running?"; return 1; }
  printf '%s\t22\n' "$ip"
}

be_hyperv_resolve() {
  local alias=$1
  be_hyperv_list | awk -F'\t' -v a="$alias" '$1 == a { print $1; exit }'
}
