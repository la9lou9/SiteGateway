#!/usr/bin/env bash
# Configure et teste l'IPsec Site A <-> Site B quand les deux PC sont sur le
# hotspot du téléphone. À lancer sur le PC A, connecté au hotspot.
#
#   ~/hotspot-ipsec.sh
#
# Le script :
#   1. lit l'adresse du hotspot (IP, préfixe, passerelle) ;
#   2. démarre OPNsense A et met son WAN dans le réseau du hotspot ;
#   3. met à jour l'IPsec de A vers l'adresse WAN prévue pour B ;
#   4. sert un script d'installation pour B sur http://<IP-A>:8000 ;
#   5. attend le tunnel, teste le ping vers le LAN de B et écrit le résultat
#      dans ~/hotspot-result.txt.
set -u
SITE="${SITE:-$HOME/Documents/infra/site-a}"
cd "$SITE" || exit 1
OPS="$SITE/opnsense"
SOCK=/tmp/opnsense-a-console.sock
B_SCRIPT=/tmp/opencode/setup-ipsec-b.sh
RESULT="$HOME/hotspot-result.txt"
PSK="${PSK:-CHANGE_ME_IPSEC_PSK}"

say() { printf '\n== %s\n' "$*"; }
die() { printf '\nERREUR: %s\n' "$*" >&2; exit 1; }

say "1. Réseau du hotspot"
iface=$(ip route show default 2>/dev/null | awk '/^default/{print $5; exit}')
[ -n "${iface:-}" ] || die "aucune connexion active. Connecte le PC au hotspot."
cidr=$(ip -4 -o addr show dev "$iface" scope global 2>/dev/null | awk '{print $4; exit}')
[ -n "${cidr:-}" ] || die "$iface n'a pas d'adresse IPv4."
host_ip="${cidr%/*}"
prefix="${cidr#*/}"
gw=$(ip route show default | awk '/^default/{print $3; exit}')
base=$(echo "$host_ip" | cut -d. -f1-3)

case "$host_ip" in
  10.26.*|10.200.*)
    die "tu es encore sur le Wi-Fi du campus ($host_ip). Connecte-toi au hotspot."
    ;;
esac

# Choisit une adresse libre dans les petits hotsposts (/24 et /28).
pick() {
  for n in "$@"; do
    if ! ping -c1 -W1 "$base.$n" >/dev/null 2>&1; then
      echo "$base.$n"
      return 0
    fi
  done
  return 1
}
A_WAN=$(pick 11 12 13 14) || die "pas d'adresse libre pour A"
B_WAN=""
for n in 12 13 14 11; do
  cand="$base.$n"
  [ "$cand" = "$A_WAN" ] && continue
  if ! ping -c1 -W1 "$cand" >/dev/null 2>&1; then B_WAN="$cand"; break; fi
done
[ -n "$B_WAN" ] || die "pas d'adresse libre pour B"

say "Hotspot : $host_ip/$prefix, passerelle $gw"
say "WAN Site A : $A_WAN/$prefix"
say "WAN Site B : $B_WAN/$prefix"

say "2. KVM"
if lsmod | grep -q '^kvm_intel'; then
  die "KVM est chargé. Lance d'abord :  sudo modprobe -r kvm_intel kvm"
fi
echo "KVM déchargé."

say "3. Démarrage d'OPNsense A"
state=$(VBoxManage showvminfo sitea-opnsense --machinereadable 2>/dev/null | awk -F= '/VMState=/{gsub(/"/,"",$2);print $2}')
if [ "$state" != "running" ]; then
  VBoxManage startvm sitea-opnsense --type headless >/dev/null || die "démarrage OPNsense"
fi

echo "Attente du menu OPNsense (max 4 min)..."
ready=0
for _ in $(seq 1 120); do
  if [ -S "$SOCK" ] && python3 "$OPS/serial-read.py" "$SOCK" 1 '' 2>/dev/null | grep -qE 'login:|Enter an option|root@OPNsense'; then
    ready=1; break
  fi
  sleep 2
done
[ "$ready" = 1 ] || die "OPNsense n'a pas atteint le menu. Regarde la console."

# Si la console est restée dans le shell, revenir au menu avant set-ips.py.
for _ in 1 2 3; do
  out=$(python3 "$OPS/serial-read.py" "$SOCK" 2 '\r' 2>/dev/null | sed 's/\x1b\[[0-9;]*[A-Za-z]//g')
  echo "$out" | grep -q 'Enter an option' && break
  if echo "$out" | grep -q 'root@OPNsense'; then
    python3 "$OPS/serial-read.py" "$SOCK" 3 'exit\r' >/dev/null 2>&1
  fi
  sleep 1
done

say "4. WAN de Site A"
python3 "$OPS/set-ips.py" --wan "$A_WAN" --wan-prefix "$prefix" --gateway "$gw" || die "set-ips.py"

say "5. IPsec de Site A -> $B_WAN"
python3 "$OPS/serial-read.py" "$SOCK" 2 '8\r' >/dev/null 2>&1
# Lit les adresses IPsec actuelles (elles changent à chaque réseau).
conns=$(python3 "$OPS/serial-read.py" "$SOCK" 4 'swanctl --list-conns\r' 2>/dev/null \
        | sed 's/\x1b\[[0-9;]*[A-Za-z]//g')
old_local=$(printf '%s\n' "$conns" | sed -n 's/.*local:  *\([0-9.]*\)\[500\].*/\1/p' | head -1)
old_remote=$(printf '%s\n' "$conns" | sed -n 's/.*remote: *\([0-9.]*\)\[500\].*/\1/p' | head -1)
old_local="${old_local:-10.200.242.11}"
old_remote="${old_remote:-10.200.243.50}"
echo "Ancien IPsec : $old_local -> $old_remote"
python3 "$OPS/serial-read.py" "$SOCK" 4 "sed -i.bak s/$old_local/$A_WAN/g /conf/config.xml\r" >/dev/null 2>&1
python3 "$OPS/serial-read.py" "$SOCK" 4 "sed -i.bak s/$old_remote/$B_WAN/g /conf/config.xml\r" >/dev/null 2>&1
# Les règles WAN IPsec avaient l'ancienne adresse du rapport (192.168.1.50).
python3 "$OPS/serial-read.py" "$SOCK" 4 "sed -i.bak s/192.168.1.50/$B_WAN/g /conf/config.xml\r" >/dev/null 2>&1
python3 "$OPS/serial-read.py" "$SOCK" 10 'configctl ipsec restart\r' >/dev/null 2>&1
python3 "$OPS/serial-read.py" "$SOCK" 6 'configctl filter reload\r' >/dev/null 2>&1

say "6. Script pour Site B"
mkdir -p /tmp/opencode
cat > "$B_SCRIPT" <<EOF
#!/bin/sh
set -e
mkdir -p /usr/local/etc/swanctl/conf.d
cat > /usr/local/etc/swanctl/conf.d/site-a.conf <<'CONF'
connections {
  site-a {
    proposals = aes256-sha256-modp2048
    version = 2
    local_addrs = $B_WAN
    remote_addrs = $A_WAN
    rekey_time = 28800
    dpd_delay = 30
    local {
      auth = psk
      id = $B_WAN
    }
    remote {
      auth = psk
      id = $A_WAN
    }
    children {
      site-a {
        esp_proposals = aes256gcm16-modp2048
        start_action = start
        dpd_action = clear
        mode = tunnel
        local_ts = 10.15.15.0/24
        remote_ts = 10.0.2.0/24
        rekey_time = 3600
      }
    }
  }
}
secrets {
  ike-site-a {
    id-0 = $B_WAN
    id-1 = $A_WAN
    secret = "$PSK"
  }
}
CONF
# Pour le test : le pare-feu de B est désactivé (à réactiver après).
pfctl -d || true
# Enlève l'ancienne connexion (adresses d'un ancien réseau) avant de recharger.
swanctl --unload --ike site-a 2>/dev/null || true
swanctl --load-all || true
swanctl --initiate --child site-a || true
echo "== LAN de B =="
ifconfig em1 | grep inet || true
echo "== SAs =="
swanctl --list-sas || true
EOF

say "7. Serveur pour B"
pkill -f '[p]ython3 -m http.server 8000' 2>/dev/null || true
( cd /tmp/opencode && python3 -m http.server 8000 --bind 0.0.0.0 >/tmp/opencode/hotspot-http.log 2>&1 & echo $! >/tmp/opencode/hotspot-http.pid )
sleep 1

cat <<EOF

============================================================
 IMPORTANT : NE CHANGE PAS LE Wi-Fi DE A PENDANT LE TEST
 Les deux PC doivent rester sur le hotspot en même temps.
============================================================

 À FAIRE MAINTENANT SUR LE PC B (OPNsense)
============================================================

1) Console OPNsense -> menu 2 -> 2 (WAN) :
     DHCP ?            n
     adresse IPv4      $B_WAN
     préfixe           $prefix
     passerelle        $gw
     serveur de noms   y
     DHCP6             n
     IPv6              Entrée
     GUI HTTP          n
     certificat        n
     restore           n

2) Vérifie le LAN (menu, ligne du haut) :
     LAN (em1) -> v4: 10.15.15.1/24

3) Console -> 8 (Shell), puis :

     fetch -o /tmp/setup-b.sh http://$host_ip:8000/setup-ipsec-b.sh
     sh /tmp/setup-b.sh

Le script B installe le tunnel, désactive son pare-feu pour le test,
et affiche "SAs".

J'attends d'abord que B télécharge le script (max 15 min), puis
je laisse 1 minute au tunnel pour s'établir.
EOF

say "8. Attente de B puis du tunnel"
echo "J'attends que B télécharge son script (max 15 min)..."
fetched=0
for _ in $(seq 1 450); do
  if grep -q 'GET /setup-ipsec-b.sh' /tmp/opencode/hotspot-http.log 2>/dev/null; then
    fetched=1; break
  fi
  sleep 2
done

sas=""
if [ "$fetched" = 1 ]; then
  echo "B a récupéré le script. Attente du tunnel : 1 minute max."
  for _ in $(seq 1 30); do
    sas=$(python3 "$OPS/serial-read.py" "$SOCK" 3 'swanctl --list-sas\r' 2>/dev/null)
    echo "$sas" | grep -q ESTABLISHED && break
    sleep 2
  done
else
  echo "B n'a pas récupéré le script dans les 15 minutes."
fi

ping_out=$(vagrant ssh sitea-web -c "ping -c 3 -W 2 10.15.15.1" 2>&1 || true)

{
  echo "date: $(date)"
  echo "hotspot: $host_ip/$prefix gw $gw"
  echo "A_WAN=$A_WAN"
  echo "B_WAN=$B_WAN"
  echo
  echo "== SAs Site A =="
  echo "$sas"
  echo
  echo "== ping 10.15.15.1 depuis le web de A =="
  echo "$ping_out"
} > "$RESULT"

say "9. Résultat"
if echo "$sas" | grep -q ESTABLISHED; then
  echo "TUNNEL: ESTABLISHED"
else
  echo "TUNNEL: PAS établi"
fi
if echo "$ping_out" | grep -q ' 0% packet loss'; then
  echo "PING vers le LAN de B: OK"
elif echo "$ping_out" | grep -q ' 100% packet loss'; then
  echo "PING vers le LAN de B: échec"
else
  echo "PING vers le LAN de B: voir le fichier"
fi

echo
echo "Résultat complet écrit dans : $RESULT"
echo "Tu peux revenir sur le campus et me le montrer."
echo
echo "Sur B, pour remettre le pare-feu :  pfctl -e"
