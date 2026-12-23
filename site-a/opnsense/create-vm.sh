#!/usr/bin/env bash
# Create the Site A OPNsense VM from the official pre-installed serial image.
#
#   ./create-vm.sh                 # auto-detect the bridged interface
#   BRIDGE=wlo1 ./create-vm.sh     # force the host NIC used for the WAN
#
# The VM is left powered off. Start it with:  VBoxManage startvm sitea-opnsense --type headless
# Then attach to the console with:            ./console.py
set -euo pipefail

VM="${VM:-sitea-opnsense}"
INTNET="${INTNET:-siteA-lan}"
RAM="${RAM:-1024}"
CPUS="${CPUS:-2}"
IMAGE="${OPNSENSE_IMAGE:-/tmp/opencode/OPNsense-26.7-serial-amd64.img.bz2}"
RAW="${OPNSENSE_RAW:-/tmp/opencode/OPNsense-26.7-serial-amd64.img}"
VDI_DIR="$HOME/VirtualBox VMs/$VM"
VDI="$VDI_DIR/$VM.vdi"
SITE_LETTER="${VM#site}"; SITE_LETTER="${SITE_LETTER%%-*}"
SERIAL="/tmp/opnsense-${SITE_LETTER}-console.sock"

die() { echo "error: $*" >&2; exit 1; }

command -v VBoxManage >/dev/null || die "VBoxManage not found"

# WAN = the interface that carries the default route (Wi-Fi or Ethernet).
BRIDGE="${BRIDGE:-$(ip route show default | awk '/^default/{print $5; exit}')}"
[ -n "$BRIDGE" ] || die "cannot detect the host interface; set BRIDGE=..."

if VBoxManage showvminfo "$VM" >/dev/null 2>&1; then
  die "VM '$VM' already exists (destroy it first: VBoxManage unregistervm '$VM' --delete)"
fi
[ -f "$IMAGE" ] || die "OPNsense image not found: $IMAGE"

# 1. Decompress the raw disk image once (about 8 GB).
if [ ! -f "$RAW" ]; then
  echo "== decompressing $IMAGE"
  bzip2 -dc "$IMAGE" > "$RAW"
fi

# 2. Convert to VDI (sparse when qemu-img is available).
mkdir -p "$VDI_DIR"
if [ ! -f "$VDI" ]; then
  if command -v qemu-img >/dev/null; then
    echo "== converting raw -> VDI with qemu-img"
    qemu-img convert -f raw -O vdi -o subformat=dynamic "$RAW" "$VDI"
  else
    echo "== converting raw -> VDI with VBoxManage (full allocation)"
    VBoxManage convertfromraw "$RAW" "$VDI" --format VDI
  fi
fi

# 3. Create the 15 GB install target (the image above is the installer medium).
TARGET="$VDI_DIR/$VM-disk.vdi"
if [ ! -f "$TARGET" ]; then
  VBoxManage createmedium disk --filename "$TARGET" --size 15360 --variant Standard >/dev/null
fi

# 4. Create the VM: em0 = bridged WAN, em1 = internal LAN, serial console.
#    The serial/vga images are installers; UEFI is required for GPT boot.
echo "== creating $VM (WAN on $BRIDGE, LAN on intnet $INTNET)"
VBoxManage createvm --name "$VM" --ostype FreeBSD_64 --register >/dev/null
VBoxManage modifyvm "$VM" \
  --memory "$RAM" --cpus "$CPUS" \
  --firmware efi --boot1 disk --boot2 none --boot3 none --boot4 none \
  --nic1 bridged --bridgeadapter1 "$BRIDGE" --nictype1 82540EM --nicpromisc1 allow-all \
  --nic2 intnet --intnet2 "$INTNET" --nictype2 82540EM --nicpromisc2 allow-all \
  --audio-driver none --graphicscontroller vmsvga --vram 16 \
  --uart1 0x3F8 4 --uartmode1 server "$SERIAL" \
  --vrde off

VBoxManage storagectl "$VM" --name SATA --add sata --controller IntelAhci --portcount 2
VBoxManage storageattach "$VM" --storagectl SATA --port 0 --device 0 \
  --type hdd --medium "$VDI"          # installer medium (ada0)
VBoxManage storageattach "$VM" --storagectl SATA --port 1 --device 0 \
  --type hdd --medium "$TARGET"       # install target (ada1, 15 GB)

rm -f "$SERIAL"
cat <<EOF

VM '$VM' created (powered off).

  start  : VBoxManage startvm $VM --type headless
  console: $(dirname "$0")/console.py            # interactive
  install: see $(dirname "$0")/README.md §2      # installer -> ada1 (15 GB)
  after install:
           VBoxManage controlvm $VM poweroff
           $(dirname "$0")/use-installed-disk.sh $VM
           VBoxManage startvm $VM --type headless

Serial socket: $SERIAL
EOF
