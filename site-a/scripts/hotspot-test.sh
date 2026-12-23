#!/usr/bin/env bash
# Test si deux PC connectés au même hotspot peuvent se parler.
# Aucun Internet nécessaire. À lancer sur le PC A.
#
#   ./hotspot-test.sh
#   WAIT=600 ./hotspot-test.sh      # attendre 10 minutes
#
set -u

PORT="${PORT:-8000}"
WAIT="${WAIT:-300}"
DIR="$(mktemp -d)"
LOG="$DIR/http.log"
trap 'kill "${srv:-}" 2>/dev/null; rm -rf "$DIR"' EXIT

iface=$(ip route show default 2>/dev/null | awk '/^default/{print $5; exit}')
if [ -z "${iface:-}" ]; then
  echo "ERREUR : aucune connexion réseau active."
  echo "Connecte d'abord le PC au hotspot du téléphone."
  exit 1
fi

cidr=$(ip -4 -o addr show dev "$iface" scope global 2>/dev/null | awk '{print $4; exit}')
if [ -z "${cidr:-}" ]; then
  echo "ERREUR : $iface n'a pas d'adresse IPv4."
  exit 1
fi
ip="${cidr%/*}"
prefix="${cidr#*/}"
gw=$(ip route show default | awk '/^default/{print $3; exit}')
base=$(echo "$ip" | cut -d. -f1-3)
suggest="$base.11"

echo "=============================================="
echo " Réseau actuel"
echo "=============================================="
echo " Interface   : $iface"
echo " IP du PC   : $ip/$prefix"
echo " Passerelle  : $gw"
echo " Adresse WAN suggérée pour OPNsense : $suggest/$prefix"
echo "   (vérifie qu'elle est libre : ping $suggest)"
case "$ip" in
  10.26.*|10.200.*)
    echo
    echo "ATTENTION : cette adresse ressemble au Wi-Fi du campus."
    echo "Connecte d'abord le PC au hotspot du téléphone."
    echo
    ;;
esac

cat > "$DIR/index.html" <<'EOF'
<!doctype html><meta charset="utf-8">
<h1>HOTSPOT OK</h1>
<p>Les deux PC se parlent.</p>
EOF

python3 -m http.server "$PORT" --bind 0.0.0.0 --directory "$DIR" >"$LOG" 2>&1 &
srv=$!
sleep 1

if ! kill -0 "$srv" 2>/dev/null; then
  echo "ERREUR : impossible de démarer le serveur sur le port $PORT."
  cat "$LOG"
  exit 1
fi

echo "=============================================="
echo " TEST"
echo "=============================================="
echo "Sur l'AUTRE PC, ouvre dans le navigateur :"
echo
echo "    http://$ip:$PORT"
echo
echo "ou, en ligne de commande Windows :"
echo
echo "    curl http://$ip:$PORT"
echo
echo "En attente d'une connexion de l'autre PC (max $WAIT s)..."
echo

ip_re=$(printf '%s' "$ip" | sed 's/\./\\./g')
found=0
for _ in $(seq 1 "$WAIT"); do
  if grep -E '"GET / HTTP/[0-9.]+" 200' "$LOG" 2>/dev/null \
       | grep -vE "^(127\\.0\\.0\\.1|${ip_re}) " | grep -q .; then
    found=1
    break
  fi
  sleep 1
done

echo
if [ "$found" -eq 1 ]; then
  echo "=============================================="
  echo " PASS — les deux PC se parlent."
  echo "=============================================="
  echo
  echo "Tu peux maintenant ouvrir les VM :"
  echo
  echo "  sudo modprobe -r kvm_intel kvm"
  echo "  cd ~/Documents/infra/site-a && vagrant up --no-provision"
  echo "  VBoxManage startvm sitea-opnsense --type headless"
  echo
  echo "Puis, quand OPNsense est prêt :"
  echo
  echo "  cd ~/Documents/infra/site-a/opnsense"
  echo "  ./set-ips.py --wan $suggest --wan-prefix $prefix --gateway $gw"
  echo
  echo "Sur le PC B, mets une autre adresse libre du même réseau,"
  echo "même préfixe ($prefix) et même passerelle ($gw)."
else
  echo "=============================================="
  echo " FAIL — aucune connexion reçue."
  echo "=============================================="
  echo
  echo "Vérifie :"
  echo "  1. les deux PC sont bien sur le MÊME hotspot ;"
  echo "  2. l'autre PC a bien ouvert http://$ip:$PORT ;"
  echo "  3. le hotspot n'isole pas les clients (option 'AP isolation')."
  echo
  echo "Si l'autre PC ne peut pas t'atteindre, l'IPsec ne marchera pas"
  echo "sur ce hotspot : utilise un routeur de voyage ou un câble Ethernet."
fi
