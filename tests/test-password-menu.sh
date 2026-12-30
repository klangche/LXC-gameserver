#!/bin/bash
# Password menu: names and set/empty shown, values never printed, changes saved safely.
# Runs in a sandbox after the installer for enshrouded (see tests/sandbox.sh).
. "$REPO/tests/lib.sh"

bash "$REPO/games/enshrouded/install-server-commands.sh" enshrouded > /tmp/inst-pw.log 2>&1
check "installer exit code" 0 "$?"

# Installed sandbox: the conf is /etc/gameserver.conf; use a throwaway secrets file.
SECRETS=$(mktemp /tmp/pw-test.XXXXXX)
printf '# Admin password\nSERVER_ROLE_0_PASSWORD=OldSecretAAA111\n# Friend password\nSERVER_ROLE_1_PASSWORD=\n# Guest password\nSERVER_ROLE_2_PASSWORD=OldSecretCCC333\n' > "$SECRETS"
chmod 600 "$SECRETS"

check "password command is a real command" "/usr/local/bin/password" "$(type -P password)"
check "passwords command is a real command" "/usr/local/bin/passwords" "$(type -P passwords)"

# Listing (not a terminal): names and state, never the values
OUT=$(SECRETS_PATH="$SECRETS" gameserver-password < /dev/null 2>&1)
check "list shows field names" "3" "$(echo "$OUT" | grep -cE 'Admin|Friend|Guest')"
check "list shows set/empty, not values" "0" "$(echo "$OUT" | grep -c 'OldSecret')"
check "list shows empty Friend" "1" "$(echo "$OUT" | grep -c 'SERVER_ROLE_1_PASSWORD.*empty')"

# Changing a value: typed twice, copy kept, mode 600, rest of file unchanged
RES=$(SECRETS_PATH="$SECRETS" bash -c '. /usr/local/lib/gameserver/common.sh; printf "NewSecret999\nNewSecret999\n" | gs_pw_change SERVER_ROLE_0_PASSWORD Admin' 2>&1)
check "change saved" "1" "$(grep -c '^SERVER_ROLE_0_PASSWORD=NewSecret999$' "$SECRETS")"
check "change keeps the other lines" "1" "$(grep -c '^SERVER_ROLE_2_PASSWORD=OldSecretCCC333$' "$SECRETS")"
check "a copy of the old file was made" "1" "$(ls "$SECRETS".bak-* 2>/dev/null | wc -l)"
check "file mode 600" "600" "$(stat -c %a "$SECRETS")"
check "the new value is not printed" "0" "$(echo "$RES" | grep -c NewSecret999)"

# Mismatch and empty input are refused
RES=$(SECRETS_PATH="$SECRETS" bash -c '. /usr/local/lib/gameserver/common.sh; printf "abc\nabd\n" | gs_pw_change SERVER_ROLE_0_PASSWORD Admin' 2>&1)
check "mismatch refused" "1" "$(grep -c '^SERVER_ROLE_0_PASSWORD=NewSecret999$' "$SECRETS")"
RES=$(SECRETS_PATH="$SECRETS" bash -c '. /usr/local/lib/gameserver/common.sh; printf "\n" | gs_pw_change SERVER_ROLE_0_PASSWORD Admin' 2>&1)
check "empty input cancels" "Cancelled, nothing changed." "$(echo "$RES" | grep -o 'Cancelled, nothing changed.')"

# Special characters: written quoted, read back exactly
SPECIAL='a#b $c!d'
SECRETS_PATH="$SECRETS" bash -c ". /usr/local/lib/gameserver/common.sh; printf '%s\n%s\n' '$SPECIAL' '$SPECIAL' | gs_pw_change SERVER_ROLE_1_PASSWORD Friend" > /dev/null 2>&1
check "special characters quoted in the file" "1" "$(grep -c "^SERVER_ROLE_1_PASSWORD='a#b \$c!d'\$" "$SECRETS")"
check "special characters read back exactly" "$SPECIAL" "$(SECRETS_PATH="$SECRETS" bash -c '. /usr/local/lib/gameserver/common.sh; gs_pw_value SERVER_ROLE_1_PASSWORD')"

# Single quote is refused
RES=$(SECRETS_PATH="$SECRETS" bash -c ". /usr/local/lib/gameserver/common.sh; printf \"it's1\nit's1\n\" | gs_pw_change SERVER_ROLE_0_PASSWORD Admin" 2>&1)
check "single quote refused" "1" "$(echo "$RES" | grep -c 'single quote')"

# Game rule: minimum length (Valheim profile sets PASSWORD_MIN=5)
RES=$(SECRETS_PATH="$SECRETS" bash -c '. /usr/local/lib/gameserver/common.sh; PASSWORD_MIN=5; printf "abc\nabc\n" | gs_pw_change SERVER_ROLE_0_PASSWORD Admin' 2>&1)
check "minimum length enforced" "1" "$(echo "$RES" | grep -c 'at least 5 characters')"

# Every game profile describes its fields (also checked in CI by tools/check-profiles.py)
check "shell banner lists the field names" "1" "$(printf 'exit\n' | bash -i 2>/dev/null | grep -c 'show or change: Admin, Friend, Guest')"

# The game's own config file (Enshrouded: userGroups in game/server/enshrouded_server.json), compared by hash
GDIR=$(mktemp -d /tmp/pw-game.XXXXXX)
mkdir -p "$GDIR/game/server"
printf '{"userGroups":[{"name":"Admin","password":"NewSecret999"},{"name":"Friend","password":"other"}]}' > "$GDIR/game/server/enshrouded_server.json"
check "config file: same value reported OK" "OK: the game config file has the new value for Admin." \
  "$(SECRETS_PATH="$SECRETS" DIR="$GDIR" PASSWORD_CONFIG=game/server/enshrouded_server.json bash -c '. /usr/local/lib/gameserver/common.sh; PASSWORD_CONFIG=game/server/enshrouded_server.json; DIR='"$GDIR"'; gs_pw_verify_file SERVER_ROLE_0_PASSWORD Admin')"
RES=$(SECRETS_PATH="$SECRETS" bash -c '. /usr/local/lib/gameserver/common.sh; PASSWORD_CONFIG=game/server/enshrouded_server.json; DIR='"$GDIR"'; gs_pw_verify_file SERVER_ROLE_1_PASSWORD Friend' 2>&1)
check "config file: other value reported, value not printed" "1 0" "$(echo "$RES" | grep -c 'still has another value') $(echo "$RES" | grep -c 'a#b\|NewSecret\|"other"')"
# Backup takes the savegame and the server config (Enshrouded profile: SAVE_SUB lists both)
BDIR=$(mktemp -d /tmp/pw-backup.XXXXXX)
mkdir -p "$BDIR/game/savegame" "$BDIR/game/server"
echo world > "$BDIR/game/savegame/world.dat"
printf '{"userGroups":[]}' > "$BDIR/game/server/enshrouded_server.json"
echo binary > "$BDIR/game/server/enshrouded_server.exe"
BOUT=$(SECRETS_PATH="$SECRETS" bash -c '. /usr/local/lib/gameserver/common.sh; DIR='"$BDIR"'; DATA_DIR=game; SAVE_CONFIG=; SAVE_SUB="savegame server/enshrouded_server.json"; gs_docker_backup' 2>&1)
BOUT_TAR=$(ls "$BDIR"/backups/savegame-*.tar.gz 2>/dev/null | head -1)
check "backup made" "1" "$([ -n "$BOUT_TAR" ] && echo 1 || echo 0)"
check "backup holds the savegame and the server config" "1 1 0" \
  "$(tar -tzf "$BOUT_TAR" | grep -c '^savegame/world.dat$') $(tar -tzf "$BOUT_TAR" | grep -c '^server/enshrouded_server.json$') $(tar -tzf "$BOUT_TAR" | grep -c 'enshrouded_server.exe')"
rm -rf "$BDIR"
# Applying a change: one recreate call; a failed or unfinished recreate is reported, not hidden
FB=$(mktemp -d /tmp/pw-fakedocker.XXXXXX)
cat > "$FB/docker" <<'FAKE'
#!/bin/bash
echo "$*" >> "$FB_LOG"
if [ "$1" = compose ]; then exit ${FB_RC:-0}; fi
if [ "$1" = inspect ]; then echo ${FB_RUN:-true}; fi
FAKE
chmod +x "$FB/docker"
FB_LOG="$FB/calls"; export FB_LOG
OUT=$(PATH="$FB:$PATH" FB_LOG="$FB_LOG" DIR="$FB" CONTAINER=enshrouded SECRETS_PATH="$SECRETS" bash -c '. /usr/local/lib/gameserver/common.sh; DIR='"$FB"'; CONTAINER=enshrouded; gs_pw_apply' 2>&1)
check "apply: one recreate call" "1" "$(grep -c 'compose up -d --force-recreate' "$FB_LOG")"
check "apply: reports running" "1" "$(echo "$OUT" | grep -c 'recreated and running')"
OUT=$(PATH="$FB:$PATH" FB_LOG="$FB_LOG" FB_RC=1 FB_RUN=false DIR="$FB" CONTAINER=enshrouded SECRETS_PATH="$SECRETS" bash -c '. /usr/local/lib/gameserver/common.sh; DIR='"$FB"'; CONTAINER=enshrouded; gs_pw_apply' 2>&1)
check "apply failure: reported as NOT running" "1" "$(echo "$OUT" | grep -c 'NOT running')"
rm -rf "$FB"

rm -rf "$GDIR"

rm -f "$SECRETS" "$SECRETS".bak-* "$SECRETS".tmp
done_tests
