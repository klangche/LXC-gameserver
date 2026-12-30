#!/bin/bash
# En gammal /usr/local/bin/update skuggar community-scripts-helperns /usr/bin/update. Installern ska
# ta bort våra egna stubbar, flytta en främmande/egen fil till backup utan att skriva över något, och
# lämna helperns update orörd.
. "$REPO/tests/lib.sh"
install -m 755 "$REPO/tests/fake-docker" /usr/local/bin/docker
for f in pct pvesh; do install -m 755 "$REPO/tests/fake-pve/$f" "/usr/local/bin/$f"; done

OUT=$(printf '\n' | var_game=valheim var_servername="Friends" var_mcp=no \
  GS_RAW="file://$REPO" GS_API="file:///nonexistent" DOCKER_HELPER="file://$REPO/tests/fake-pve/docker-helper.sh" \
  bash "$REPO/install.sh" 2>&1)
check "install.sh exit code" 0 "$?"
md5sum /usr/bin/update > /tmp/helper-update.md5
BK=/var/backups/gameserver
rerun() { bash /opt/valheim/install-server-commands.sh valheim 2>&1; }

# 1. Egen update (inte vår stub) flyttas till backup och meddelas
echo 'echo old game update' > /usr/local/bin/update && chmod 755 /usr/local/bin/update
LOG1=$(rerun)
check "own old update is gone from /usr/local/bin" no "$([ -e /usr/local/bin/update ] && echo yes || echo no)"
check "own old update is kept in a backup" 1 "$(grep -l 'old game update' $BK/legacy-commands-*/update.* 2>/dev/null | wc -l)"
check "the move is reported" 1 "$(echo "$LOG1" | grep -c 'flyttade det gamla kommandot update till')"
check "helper's update runs after the move" /usr/bin/update "$(type -P update)"

# 2. Ny omkörning med en ny egen update skriver inte över den förra backupen
echo 'echo second old update' > /usr/local/bin/update && chmod 755 /usr/local/bin/update
rerun > /dev/null
check "second move keeps the first backup (no overwrite)" 2 \
  "$(grep -l -e 'old game update' -e 'second old update' $BK/legacy-commands-*/update.* 2>/dev/null | wc -l)"

# 3. Vår egen gamla stub tas bort, ingen backup behövs
printf 'exec bash /usr/local/lib/gameserver/update-lxc.sh "$@"\n' > /usr/local/bin/update && chmod 755 /usr/local/bin/update
rerun > /dev/null
check "our own old stub is removed" no "$([ -e /usr/local/bin/update ] && echo yes || echo no)"
check "our own old stub is not kept in a backup" 0 \
  "$(grep -l 'update-lxc.sh' $BK/legacy-commands-*/update.* 2>/dev/null | wc -l)"

# 4. Helperns update orörd, och gameserver-check godkänner läget
check "helper's /usr/bin/update unchanged" 0 "$(md5sum --quiet -c /tmp/helper-update.md5 > /dev/null 2>&1; echo $?)"
gameserver-check > /tmp/check-legacy.log 2>&1
check "gameserver-check passes after the move" 0 "$?"

[ "$FAILS" = 0 ] || cat /tmp/check-legacy.log
done_tests
