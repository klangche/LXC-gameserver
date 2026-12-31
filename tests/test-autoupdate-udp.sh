#!/bin/bash
# Player check for servers that do not answer A2S (PLAYER_QUERY=udp:PORTS): counts UDP packets with
# iptables counters. Unclear must mean wait: first run, counter reset, or no iptables gives no answer.
. "$REPO/tests/lib.sh"
FAKE=/var/lib/fake-ipt
mkdir -p "$FAKE" /var/lib/gameserver
rm -f "$FAKE/rule"
cat > /usr/local/bin/iptables <<'IPTEOF'
#!/bin/bash
S=/var/lib/fake-ipt
case "$*" in
  *"-C PREROUTING"*) [ -f "$S/rule" ] ;;
  *"-I PREROUTING"*) touch "$S/rule" ;;
  *"-nvxL"*) echo "Chain PREROUTING (policy ACCEPT)"; echo "pkts bytes target prot opt in out source destination"
             echo "$(cat "$S/pkts") 0 RETURN udp -- * * 0.0.0.0/0 0.0.0.0/0 multiport dports 2456,2457,2458 /* gameserver-autoupdate */" ;;
esac
IPTEOF
chmod +x /usr/local/bin/iptables
printf 'GAME=valheim\nMODE=docker\nDIR=/opt/valheim\nCONTAINER=valheim\nGAME_LOG=\nDATA_DIR=config\nPLAYER_QUERY=udp:2456,2457,2458\n' > /etc/gameserver.conf
. "$REPO/lib/common.sh"

set_pkts() { echo "$1" > "$FAKE/pkts"; }
set_pkts 5
gs_au_udp_players 2456,2457,2458
check "first run: rule added, no answer" "" "$UDP_P"
gs_au_udp_players 2456,2457,2458
check "second run: sets the baseline, no answer" "" "$UDP_P"
gs_au_udp_players 2456,2457,2458
check "third run, no packets: idle (0)" "0" "$UDP_P"
set_pkts 9
gs_au_udp_players 2456,2457,2458
check "a few stray packets (4): still empty (0)" "0" "$UDP_P"
set_pkts 70
gs_au_udp_players 2456,2457,2458
check "sustained traffic (61 in a minute): busy (1)" "1" "$UDP_P"
gs_au_udp_players 2456,2457,2458
check "no packets again: idle (0)" "0" "$UDP_P"
set_pkts 2
gs_au_udp_players 2456,2457,2458
check "counter went down (reset): no answer" "" "$UDP_P"
gs_au_udp_players 2456,2457,2458
check "after a reset: idle again (0)" "0" "$UDP_P"
UDP_P=x
PATH=/nonexistent gs_au_udp_players 2456
check "no iptables on PATH: no answer" "" "$UDP_P"
rm -f /usr/local/bin/iptables
done_tests
