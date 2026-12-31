#!/bin/bash
# Auto-update after a failed update: retry with a limit, start a server a failed update left stopped,
# never start one that the owner stopped. Update, start and server state are stubs here.
. "$REPO/tests/lib.sh"
T=$(mktemp -d)
printf 'GAME=valheim\nMODE=docker\nDIR=%s\nCONTAINER=valheim\nGAME_LOG=\nDATA_DIR=config\nAPP_ID=\nINSTALL_DIR=%s\nPLAYER_QUERY=\n' "$T" "$T" > /etc/gameserver.conf
printf 'AUTO_UPDATE=on\nUPDATE_WHEN_ONLINE=on\nIDLE_MINUTES=0\nCHECK_EVERY=0\n' > /etc/gameserver-autoupdate.conf
. "$REPO/lib/common.sh"
AU_STATE_DIR="$T/state"; AU_STATE="$AU_STATE_DIR/auto-update.state"; AU_LOG="$T/au.log"
# gs_update runs in a subshell in the real code, so the server state lives in a file
gs_update() { echo u >> "$T/calls"; [ "$UPD_RC" = 0 ] && return 0; [ "$UPD_STOPS" = 1 ] && echo 0 > "$T/running"; return 1; }
gs_au_running() { [ "$(cat "$T/running" 2>/dev/null)" = 1 ]; }
gs_au_up() { gs_au_running; }
gs_au_players() { echo 0; }
gs_au_check() { PENDING=; [ "$PENDING_ON" = 1 ] && PENDING="$BUILD"; return 0; }
gs_start() { echo s >> "$T/starts"; [ "$START_OK" = 1 ] && echo 1 > "$T/running"; return 0; }
skip_wait() { sed -i 's/^NEXT_TRY=.*/NEXT_TRY=0/; s/^NEXT_REVIVE=.*/NEXT_REVIVE=0/' "$AU_STATE"; }
count() { grep -c . "$1" 2>/dev/null || echo 0; }
reset() { rm -rf "$AU_STATE_DIR" "$T/calls" "$T/starts" "$AU_LOG"; BUILD=build:2; PENDING_ON=1; UPD_STOPS=0; START_OK=0; echo 1 > "$T/running"; }

reset; UPD_RC=1
gs_au_run
check "fail once: one attempt, result fail" "1 fail" "$(count "$T/calls") $(sed -n "s/^LAST_RESULT='\(.*\)'/\1/p" "$AU_STATE")"
skip_wait; UPD_RC=0
gs_au_run
check "fail once, then success: second attempt" "2 ok" "$(count "$T/calls") $(sed -n "s/^LAST_RESULT='\(.*\)'/\1/p" "$AU_STATE")"
gs_au_run
check "after success the same build is not tried again" 2 "$(count "$T/calls")"

reset; UPD_RC=1
gs_au_run; skip_wait; gs_au_run; skip_wait; gs_au_run
check "fails until it gives up: 3 attempts" 3 "$(count "$T/calls")"
skip_wait; gs_au_run
check "gave up: no fourth attempt" 3 "$(count "$T/calls")"
check "gave up: logged clearly" 1 "$(grep -c 'giving up until a newer version' "$AU_LOG")"
BUILD=build:3; UPD_RC=0
gs_au_run
check "newer build starts fresh: attempt and success" "4 ok 0" "$(count "$T/calls") $(sed -n "s/^LAST_RESULT='\(.*\)'/\1/p" "$AU_STATE") $(sed -n 's/^AU_FAILS=//p' "$AU_STATE")"

reset; UPD_RC=1; UPD_STOPS=1
gs_au_run
check "failed and left stopped: revive armed" "1 1" "$(count "$T/calls") $(sed -n 's/^REVIVE=//p' "$AU_STATE")"
gs_au_run
check "revive: first try fails, stays armed" "1 1" "$(count "$T/starts") $(sed -n 's/^REVIVE=//p' "$AU_STATE")"
skip_wait; START_OK=1
gs_au_run
check "revive: second try starts it and disarms" "2 0 1" "$(count "$T/starts") $(sed -n 's/^REVIVE=//p' "$AU_STATE") $(cat "$T/running")"

reset; UPD_RC=1; UPD_STOPS=1; START_OK=1
gs_au_run
gs_au_forget_revive
echo 0 > "$T/running"
gs_au_run
check "owner stopped it: not started again" "0 0" "$(count "$T/starts") $(sed -n 's/^REVIVE=//p' "$AU_STATE")"

rm -f /etc/gameserver.conf /etc/gameserver-autoupdate.conf
rm -rf "$T"
done_tests
