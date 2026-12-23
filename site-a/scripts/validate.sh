#!/usr/bin/env bash
# Site A acceptance tests 1-4 (test 2 stops/restores Keepalived on the MASTER).
# Run from anywhere: site-a/scripts/validate.sh
set -u
cd "$(dirname "$0")/.." || exit 1

WAN="${WAN:-192.168.0.11}"
VIP="${VIP:-10.0.2.100}"
MASTER="${MASTER:-sitea-haproxy-master}"
BACKUP="${BACKUP:-sitea-haproxy-backup}"
WEB="${WEB:-sitea-web}"
DB_PASS="${DB_PASS:-CHANGE_ME_DB_PASSWORD}"
PASS=0
FAIL=0

ok()  { printf 'PASS  %s\n' "$1"; PASS=$((PASS+1)); }
bad() { printf 'FAIL  %s\n' "$1"; FAIL=$((FAIL+1)); }
code() { curl -s -o /dev/null -m3 -w '%{http_code}' "http://$WAN/"; }
vipcode() { curl -s -o /dev/null -m3 -w '%{http_code}' "http://$VIP/"; }

restore() {
  vagrant ssh "$MASTER" -c "sudo systemctl start keepalived" >/dev/null 2>&1 || true
  vagrant ssh "$MASTER" -c "sudo systemctl start haproxy" >/dev/null 2>&1 || true
  vagrant ssh "$WEB" -c "sudo systemctl start apache2" >/dev/null 2>&1 || true
}
trap restore EXIT

echo "== test 1: public web (WAN $WAN)"
[ "$(code)" = "200" ] && ok "HTTP 200 through OPNsense DNAT" || bad "HTTP code $(code)"

echo "== test 2: Keepalived failover"
before=$(code)
vagrant ssh "$MASTER" -c "sudo systemctl stop keepalived" >/dev/null 2>&1
moved=0
for _ in $(seq 1 40); do
  [ "$(vagrant ssh "$BACKUP" -c "ip -o a show enp0s8 | grep -c 'inet $VIP'" 2>/dev/null)" = "1" ] && { moved=1; break; }
  sleep 0.25
done
[ "$moved" = "1" ] && ok "VIP moved to the backup" || bad "VIP did not move"
[ "$(code)" = "200" ] && ok "site still 200 after failover" || bad "site not serving after failover"
vagrant ssh "$MASTER" -c "sudo systemctl start keepalived" >/dev/null 2>&1
back=0
for _ in $(seq 1 40); do
  [ "$(vagrant ssh "$MASTER" -c "ip -o a show enp0s8 | grep -c 'inet $VIP'" 2>/dev/null)" = "1" ] && { back=1; break; }
  sleep 0.25
done
[ "$back" = "1" ] && ok "VIP preempted back to the master" || bad "VIP did not preempt back"

echo "== test 3: database from the web server"
rows=$(vagrant ssh "$WEB" -c "mysql -h 10.0.2.8 -u app -p'$DB_PASS' -N -e 'SELECT COUNT(*) FROM appdb.employees;'" 2>/dev/null | tr -d '[:space:]')
[ -n "$rows" ] && [ "$rows" -ge 1 ] 2>/dev/null && ok "app@web can query appdb ($rows rows)" || bad "DB login/query failed"

echo "== test 4: MySQL is not reachable from the WAN"
if nc -z -w4 "$WAN" 3306 >/dev/null 2>&1; then bad "port 3306 answered from the WAN"; else ok "port 3306 timed out (filtered)"; fi

echo
echo "======== $PASS passed, $FAIL failed ========"
[ "$FAIL" -eq 0 ]
