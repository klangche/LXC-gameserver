#!/bin/bash
# Enshrouded save folder: read from saveDirectory in the active config; backup fails clearly without a world.
. "$REPO/tests/lib.sh"
bash "$REPO/games/enshrouded/install-server-commands.sh" enshrouded > /tmp/inst-save.log 2>&1
check "installer exit code" 0 "$?"

T=$(mktemp -d /tmp/save-test.XXXXXX)
mkdir -p "$T/game/server/savegame" "$T/game/server"
printf '{"saveDirectory":"./savegame","userGroups":[]}' > "$T/game/server/enshrouded_server.json"
echo world > "$T/game/server/savegame/world0.ksd"

REL=$(bash -c ". /usr/local/lib/gameserver/common.sh; DATA_DIR=game; SAVE_CONFIG=server/enshrouded_server.json; SAVE_KEY=saveDirectory; DIR=$T; cd $T; gs_save_rel")
check "saveDirectory ./savegame resolves to server/savegame" "server/savegame" "$REL"

# With a world: the archive has the world and the config
OUT=$(bash -c ". /usr/local/lib/gameserver/common.sh; DATA_DIR=game; SAVE_SUB=; SAVE_CONFIG=server/enshrouded_server.json; SAVE_KEY=saveDirectory; DIR=$T; gs_docker_backup" 2>&1)
TAR=$(ls "$T"/backups/savegame-*.tar.gz 2>/dev/null | head -n1)
check "backup with a world: archive made" 1 "$([ -n "$TAR" ] && echo 1 || echo 0)"
check "backup holds the world and the config" "1 1" \
  "$(tar -tzf "$TAR" | grep -c '^server/savegame/world0.ksd$') $(tar -tzf "$TAR" | grep -c '^server/enshrouded_server.json$')"

# Without a world: fail, say so, no archive
rm -f "$T"/backups/savegame-*.tar.gz "$T/game/server/savegame/world0.ksd"
OUT=$(bash -c ". /usr/local/lib/gameserver/common.sh; DATA_DIR=game; SAVE_SUB=; SAVE_CONFIG=server/enshrouded_server.json; SAVE_KEY=saveDirectory; DIR=$T; gs_docker_backup; echo rc=\$?" 2>&1)
check "no world: clear message and exit 1" "1 1" "$(echo "$OUT" | grep -c 'no world found') $(echo "$OUT" | grep -c 'rc=1')"
check "no world: no archive written" 0 "$(ls "$T"/backups/savegame-*.tar.gz 2>/dev/null | wc -l)"

# Config without saveDirectory (e.g. an image that does not write it): refused
printf '{"userGroups":[]}' > "$T/game/server/enshrouded_server.json"
OUT=$(bash -c ". /usr/local/lib/gameserver/common.sh; DATA_DIR=game; SAVE_SUB=; SAVE_CONFIG=server/enshrouded_server.json; SAVE_KEY=saveDirectory; DIR=$T; gs_docker_backup" 2>&1)
check "no saveDirectory: refused, nothing saved" "1 0" "$(echo "$OUT" | grep -c 'has no saveDirectory') $(ls "$T"/backups/savegame-*.tar.gz 2>/dev/null | wc -l)"

# Config without saveDirectory and the image default set: uses ./savegame and says so
mkdir -p "$T/game/server/savegame"; echo world > "$T/game/server/savegame/world0.ksd"
OUT=$(bash -c ". /usr/local/lib/gameserver/common.sh; DATA_DIR=game; SAVE_SUB=; SAVE_CONFIG=server/enshrouded_server.json; SAVE_KEY=saveDirectory; SAVE_DEFAULT=./savegame; DIR=$T; gs_docker_backup" 2>&1)
check "image default used and said out loud" "1 1" "$(echo "$OUT" | grep -c 'using the image default ./savegame') $(ls "$T"/backups/savegame-*.tar.gz 2>/dev/null | wc -l)"

# Only the newest 3 savegame backups are kept; other files in backups/ are never touched
for s in 20200101-000000 20200102-000000 20200103-000000 20200104-000000; do echo old > "$T/backups/savegame-$s.tar.gz"; done
echo mine > "$T/backups/by-hand.tar.gz"
OUT=$(bash -c ". /usr/local/lib/gameserver/common.sh; DATA_DIR=game; SAVE_SUB=; SAVE_CONFIG=server/enshrouded_server.json; SAVE_KEY=saveDirectory; DIR=$T; gs_docker_backup" 2>&1)
check "prune: 3 newest savegame backups kept, the two oldest removed" "3 0 0" \
  "$(ls "$T"/backups/savegame-*.tar.gz | wc -l) $(ls "$T"/backups/savegame-20200101-* 2>/dev/null | wc -l) $(ls "$T"/backups/savegame-20200102-* 2>/dev/null | wc -l)"
check "prune: a file that is not a savegame backup is kept" 1 "$([ -e "$T/backups/by-hand.tar.gz" ] && echo 1 || echo 0)"

# Fewer than 3 backups: nothing is removed
T2=$(mktemp -d /tmp/save-prune-few.XXXXXX)
mkdir -p "$T2/game/server/savegame" "$T2/backups"
printf '{"saveDirectory":"./savegame","userGroups":[]}' > "$T2/game/server/enshrouded_server.json"
echo world > "$T2/game/server/savegame/world0.ksd"
echo old > "$T2/backups/savegame-20200101-000000.tar.gz"
echo old > "$T2/backups/savegame-20200102-000000.tar.gz"
bash -c ". /usr/local/lib/gameserver/common.sh; DATA_DIR=game; SAVE_SUB=; SAVE_CONFIG=server/enshrouded_server.json; SAVE_KEY=saveDirectory; DIR=$T2; gs_docker_backup" > /dev/null 2>&1
check "fewer than 3: both old backups kept, new one added" "3 1 1" \
  "$(ls "$T2"/backups/savegame-*.tar.gz | wc -l) $(ls "$T2"/backups/savegame-20200101-* 2>/dev/null | wc -l) $(ls "$T2"/backups/savegame-20200102-* 2>/dev/null | wc -l)"
rm -rf "$T2"

# New backup does not verify: nothing is removed, the failure is said out loud
T3=$(mktemp -d /tmp/save-prune-bad.XXXXXX)
mkdir -p "$T3/game/server/savegame" "$T3/backups"
printf '{"saveDirectory":"./savegame","userGroups":[]}' > "$T3/game/server/enshrouded_server.json"
echo world > "$T3/game/server/savegame/world0.ksd"
for s in 20200101-000000 20200102-000000 20200103-000000 20200104-000000; do echo old > "$T3/backups/savegame-$s.tar.gz"; done
OUT3=$(bash -c ". /usr/local/lib/gameserver/common.sh; gs_backup_verified() { return 1; }; DATA_DIR=game; SAVE_SUB=; SAVE_CONFIG=server/enshrouded_server.json; SAVE_KEY=saveDirectory; DIR=$T3; gs_docker_backup; echo rc=\$?" 2>&1)
check "new backup does not verify: all 4 old kept, failure reported" "1 4 1" \
  "$(echo "$OUT3" | grep -c 'did not verify') $(ls "$T3"/backups/savegame-2020* | wc -l) $(echo "$OUT3" | grep -c 'rc=1')"
rm -rf "$T3"

rm -rf "$T"
done_tests
