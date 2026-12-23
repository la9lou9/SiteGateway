#!/usr/bin/env bash
# After installing OPNsense to the 15 GB target, detach the installer medium
# and boot from the installed disk.
#
#   ./use-installed-disk.sh sitea-opnsense
set -euo pipefail

VM="${1:-sitea-opnsense}"
VDI="$HOME/VirtualBox VMs/$VM/$VM-disk.vdi"

state=$(VBoxManage showvminfo "$VM" --machinereadable | awk -F= '/VMState=/{gsub(/"/,"",$2); print $2}')
[ "$state" = "poweroff" ] || { echo "power off $VM first (state: $state)" >&2; exit 1; }
[ -f "$VDI" ] || { echo "missing target disk: $VDI" >&2; exit 1; }

VBoxManage storageattach "$VM" --storagectl SATA --port 0 --device 0 --type hdd --medium none
VBoxManage storageattach "$VM" --storagectl SATA --port 1 --device 0 --type hdd --medium none
VBoxManage storageattach "$VM" --storagectl SATA --port 0 --device 0 --type hdd --medium "$VDI"
echo "$VM will now boot from $VDI"
