#!/bin/bash
# A failed step in gameserver-update must not be reported as "Done" / "Update finished".
. "$REPO/tests/lib.sh"
cat > /usr/local/bin/docker <<'DEOF'
#!/bin/bash
# FAKE_WANT: published ports from compose; FAKE_NOFIX=1: recreating does not fix the ports
F=/var/lib/fake-docker
case "$*" in
  "compose pull") exit 0 ;;
  "compose up -d") exit "${FAKE_UP:-0}" ;;
  "compose up -d --force-recreate") echo recreate >> "$F.log"; [ "${FAKE_NOFIX:-0}" = 1 ] || touch "$F.fixed"; exit 0 ;;
  "compose restart") exit 0 ;;
  inspect*PortBindings*) echo "${FAKE_WANT:-}" ;;
  inspect*) echo "${FAKE_STATUS:-running}" ;;
  port*) [ -f "$F.fixed" ] && echo "0.0.0.0:2456" || echo "${FAKE_PORT_OUT:-}" ;;
  *) exit 0 ;;
esac
DEOF
chmod +x /usr/local/bin/docker
T=$(mktemp -d)
printf 'GAME=valheim\nMODE=docker\nDIR=%s\nCONTAINER=valheim\nGAME_LOG=\nDATA_DIR=config\nAPP_ID=\nINSTALL_DIR=%s\nPLAYER_QUERY=\n' "$T" "$T" > /etc/gameserver.conf
. "$REPO/lib/common.sh"
gs_docker_backup() { return 0; }
gs_docker_versions() { return 0; }
export GS_START_WAIT=0

OUT=$(FAKE_UP=0 FAKE_STATUS=running gs_docker_update 2>&1); RC=$?
check "all steps ok: exit 0" 0 "$RC"
check "all steps ok: says Done" 1 "$(echo "$OUT" | grep -c '^Done\.')"

OUT=$(FAKE_UP=1 FAKE_STATUS=exited gs_docker_update 2>&1); RC=$?
check "compose up fails: exit 1" 1 "$RC"
check "compose up fails: says UPDATE FAILED, not Done" "1 0" "$(echo "$OUT" | grep -c 'UPDATE FAILED') $(echo "$OUT" | grep -c '^Done\.')"
check "compose up fails: tells the server is NOT running" 1 "$(echo "$OUT" | grep -c 'NOT running')"

OUT=$(FAKE_UP=0 FAKE_STATUS=restarting gs_docker_update 2>&1); RC=$?
check "running check fails after restart: exit 1" 1 "$RC"
check "running check fails: UPDATE FAILED, not Done" "1 0" "$(echo "$OUT" | grep -c 'UPDATE FAILED') $(echo "$OUT" | grep -c '^Done\.')"

OUT=$(FAKE_UP=1 FAKE_STATUS=running gs_docker_restart 2>&1); RC=$?
check "restart: compose up fails: exit 1, message" "1 1" "$RC $(echo "$OUT" | grep -c 'Could not start the server')"

# Published ports: running but not reachable is not "up"
rm -f /var/lib/fake-docker.fixed /var/lib/fake-docker.log
OUT=$(FAKE_UP=0 FAKE_STATUS=running FAKE_WANT=2456/udp gs_docker_update 2>&1); RC=$?
check "ports missing, recreate fixes them: exit 0" "0 1" "$RC $(grep -c recreate /var/lib/fake-docker.log)"
check "ports missing, recreate fixes them: says Done" 1 "$(echo "$OUT" | grep -c '^Done\.')"

rm -f /var/lib/fake-docker.fixed /var/lib/fake-docker.log
OUT=$(FAKE_UP=0 FAKE_STATUS=running FAKE_WANT=2456/udp FAKE_NOFIX=1 gs_docker_restart 2>&1); RC=$?
check "ports still missing after recreate: exit 1" 1 "$RC"
check "ports still missing: says NOT reachable" 1 "$(echo "$OUT" | grep -c 'NOT reachable')"
check "ports still missing: not reported as restarting" 0 "$(echo "$OUT" | grep -c 'Server restarting')"

rm -f /var/lib/fake-docker.fixed /var/lib/fake-docker.log
OUT=$(FAKE_UP=0 FAKE_STATUS=running gs_docker_restart 2>&1); RC=$?
check "host networking (no published ports): exit 0, no recreate" "0 0" "$RC $(grep -c recreate /var/lib/fake-docker.log 2>/dev/null || echo 0)"

rm -f /usr/local/bin/docker /var/lib/fake-docker.fixed /var/lib/fake-docker.log
rm -rf "$T"
done_tests
