#!/bin/bash
# Fresh install with var_autoupdate=no: auto-update must end up off (timer disabled, conf OFF).
# Default (no var_autoupdate) is covered by test-install.sh, which expects AUTO_UPDATE=on.
. "$REPO/tests/lib.sh"
install -m 755 "$REPO/tests/fake-docker" /usr/local/bin/docker
for f in pct pvesh; do install -m 755 "$REPO/tests/fake-pve/$f" "/usr/local/bin/$f"; done

OUT=$(printf '\n' | var_game=valheim var_servername="Friends" var_mcp=no var_autoupdate=no \
  GS_RAW="file://$REPO" GS_API="file:///nonexistent" DOCKER_HELPER="file://$REPO/tests/fake-pve/docker-helper.sh" \
  bash "$REPO/install.sh" 2>&1)
check "install.sh exit code with var_autoupdate=no" 0 "$?"
check "auto-update conf is OFF" 1 "$(grep -c '^AUTO_UPDATE=off$' /etc/gameserver-autoupdate.conf)"
check "auto-update timer is not enabled" 0 "$(ls /etc/systemd/system/timers.target.wants/gameserver-autoupdate.timer 2>/dev/null | wc -l)"
[ "$FAILS" = 0 ] || echo "$OUT"
done_tests
