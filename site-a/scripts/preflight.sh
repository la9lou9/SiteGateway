#!/usr/bin/env bash
# Read-only preflight for the Site A lab on this host.
#   ./scripts/preflight.sh
set -uo pipefail

ok=0
warn=0
fail=0
ok()   { printf '  OK    %s\n' "$*"; ok=$((ok+1)); }
warn() { printf '  WARN  %s\n' "$*"; warn=$((warn+1)); }
bad()  { printf '  FAIL  %s\n' "$*"; fail=$((fail+1)); }

echo "== tools"
for c in VBoxManage vagrant ansible ansible-playbook; do
  command -v "$c" >/dev/null && ok "$c $($c --version 2>/dev/null | head -1)" || bad "$c missing"
done

echo "== VirtualBox"
folder=$(VBoxManage list systemproperties 2>/dev/null | awk -F': *' '/Default machine folder/{print $2}')
if [ -d "$folder" ] && [ -w "$folder" ]; then ok "machine folder $folder"; else bad "machine folder missing: $folder"; fi
if lsmod | grep -qE '^kvm'; then
  bad "KVM is loaded: sudo modprobe -r kvm_intel kvm"
else
  ok "KVM is not loaded"
fi

echo "== memory"
avail=$(awk '/MemAvailable/{printf "%d", $2/1024}' /proc/meminfo)
total=$(awk '/MemTotal/{printf "%d", $2/1024}' /proc/meminfo)
if [ "$avail" -ge 4000 ]; then ok "${avail} MB available of ${total} MB"; else warn "${avail} MB available of ${total} MB (lab needs ~3.9 GB)"; fi

echo "== WAN"
bridge=$(ip route show default | awk '/^default/{print $5; exit}')
if [ -n "$bridge" ]; then ok "default route on $bridge"; else bad "no default route"; fi
if VBoxManage list bridgedifs | grep -q "^Name: *$bridge\$"; then ok "$bridge is bridgeable"; else warn "$bridge not listed by VirtualBox"; fi
for ip in 192.168.0.11 192.168.0.50; do
  if ping -c1 -W1 "$ip" >/dev/null 2>&1; then bad "$ip answers (in use)"; else ok "$ip free"; fi
done

echo "== project"
cd "$(dirname "$0")/../.." || exit 1
vagrant box list 2>/dev/null | grep -q '^ubuntu/jammy64' && ok "box ubuntu/jammy64 present" || warn "box ubuntu/jammy64 will be downloaded (~600 MB)"
[ -f /tmp/opencode/OPNsense-26.7-serial-amd64.img.bz2 ] && ok "OPNsense serial image present" || warn "OPNsense image missing (see site-a/opnsense/create-vm.sh)"
for p in 2201 2202 2203 2204; do
  if ss -ltn "sport = :$p" 2>/dev/null | grep -q LISTEN; then bad "host port $p busy"; else ok "host port $p free"; fi
done
if VBoxManage showvminfo sitea-opnsense >/dev/null 2>&1; then
  ok "VM sitea-opnsense exists ($(VBoxManage showvminfo sitea-opnsense --machinereadable | awk -F= '/VMState=/{gsub(/"/,"",$2);print $2}'))"
else
  warn "VM sitea-opnsense not created yet"
fi

echo
echo "== $ok ok, $warn warning(s), $fail blocking"
[ "$fail" -eq 0 ]
