#!/bin/bash
# shellcheck disable=SC1090
# Gemensamt bibliotek för alla serverkommandon. Läser /etc/gameserver.conf.
# MODE=docker: spelet körs i en container via docker compose.
# MODE=native: spelet körs som en systemd-tjänst, uppdateras med steamcmd.
# GAME_LOG tomt = använd docker logs. APP_ID tomt = imagen uppdaterar spelet själv.

CONF=/etc/gameserver.conf
if [ ! -f "$CONF" ]
then
  echo "Saknar $CONF. Kör install-server-commands.sh först."
  exit 1
fi
. "$CONF"
SECRETS_PATH="${SECRETS_PATH:-$DIR/$SECRETS_FILE}"

# Anropar gs_<MODE>_<kommando>
gs_dispatch() {
  local fn="gs_${MODE}_$1"
  shift
  if declare -F "$fn" > /dev/null
  then
    "$fn" "$@"
  else
    echo "MODE=$MODE stöds inte för det här kommandot."
    exit 1
  fi
}

gs_start()     { gs_dispatch start; }
gs_stop()      { gs_dispatch stop; }
gs_restart()   { gs_dispatch restart; }
gs_status()    { gs_dispatch status; }
gs_serverlog() { gs_dispatch serverlog; }
gs_logs()      { gs_dispatch logs; }
gs_backup()    { gs_dispatch backup; }
gs_versions()  { gs_dispatch versions; }
gs_update()    { gs_dispatch update; }
gs_logtail()   { gs_dispatch taillog "${1:-100}"; }

gs_secrets() {
  if [ -f "$SECRETS_PATH" ]
  then
    echo "Password fields in $SECRETS_PATH (values are never shown):"
    sed -E 's/^([A-Za-z0-9_]+)=.*/\1=<hidden>/' "$SECRETS_PATH"
    echo
  fi
  nano "$SECRETS_PATH"
  echo
  echo "$1"
}

# ---------------------------------------------------------------- Lösenord (meny)
# Fälten kommer från PASSWORD_FIELDS i /etc/gameserver.conf: "Namn|NYCKEL,Namn|NYCKEL".
# Värden visas aldrig, utom när man väljer "s" i en terminal. Värden skickas aldrig som argument.

gs_pw_list() {
  local E
  echo "${PASSWORD_FIELDS:-}" | tr ',' '\n' | while IFS= read -r E
  do
    [ -n "$E" ] || continue
    printf '%s\t%s\n' "$(echo "${E%%|*}" | sed 's/^ *//;s/ *$//')" "${E#*|}"
  done
}

# Värdet för en nyckel (citattecken runt värdet tas bort). Används för "s" och för kontrollen efter omstart.
gs_pw_value() {
  sed -n "s/^$1=//p" "$SECRETS_PATH" | tail -n1 | sed -E "s/^'(.*)'\$/\1/"
}

gs_pw_change() {
  local KEY=$1 NAME=$2 NEW CHECK SN BK
  echo
  echo "New value for $NAME ($KEY). Nothing is shown while you type. Empty line = cancel."
  IFS= read -rs -p "New value: " NEW || return 1
  echo
  [ -n "$NEW" ] || { echo "Cancelled, nothing changed."; return 1; }
  IFS= read -rs -p "Type it again: " CHECK || return 1
  echo
  [ "$NEW" = "$CHECK" ] || { echo "The two values differ. Nothing changed."; return 1; }
  case "$NEW" in *"'"*) echo "Not saved: a single quote (') is not allowed."; return 1 ;; esac
  if [ -n "${PASSWORD_MIN:-}" ] && [ "${#NEW}" -lt "$PASSWORD_MIN" ]
  then
    echo "Not saved: at least $PASSWORD_MIN characters are needed."; return 1
  fi
  if [ "${PASSWORD_NOT_IN_NAME:-}" = 1 ]
  then
    SN=$(sed -n 's/^SERVER_NAME=//p' "$DIR/.env" 2>/dev/null | tail -n1 | sed -E "s/^['\"]?(.*)['\"]?\$/\1/")
    if [ -n "$SN" ] && [[ "$SN" == *"$NEW"* ]]
    then
      echo "Not saved: the password may not be part of the server name."; return 1
    fi
  fi
  BK="$SECRETS_PATH.bak-$(date +%Y%m%d-%H%M%S)"
  cp -p -- "$SECRETS_PATH" "$BK" || { echo "Not saved: could not make a copy."; return 1; }
  echo "Copy of the old file (mode 600, contains the old values): $BK"
  # Värdet går via stdin; citattecken runt det om det innehåller specialtecken.
  printf '%s' "$NEW" | python3 -c '
import os, re, sys
key, path = sys.argv[1], sys.argv[2]
val = sys.stdin.read()
if re.search(r"[^A-Za-z0-9._~!@%^*+,:=/-]", val):
    val = chr(39) + val + chr(39)
out, done = [], False
for line in open(path).read().split("\n"):
    if not done and line.startswith(key + "="):
        out.append(key + "=" + val); done = True
    else:
        out.append(line)
if not done:
    out.append(key + "=" + val)
tmp = path + ".tmp"
fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
with os.fdopen(fd, "w") as f:
    f.write("\n".join(out))
os.replace(tmp, path)
' "$KEY" "$SECRETS_PATH" || { echo "Not saved: could not write $SECRETS_PATH (the copy is kept)."; return 1; }
  echo "Saved $NAME."
  return 0
}

# Kontroll mot spelets egen configfil (PASSWORD_CONFIG i profilen). Jämförs med hash, värdet visas inte.
# Enshrouded: "userGroups" med "name" och "password" i enshrouded_server.json (format enligt dokumentationen).
gs_pw_verify_file() {
  local KEY=$1 NAME=$2
  [ -n "${PASSWORD_CONFIG:-}" ] || return 0
  printf '%s' "$(gs_pw_value "$KEY")" | python3 -c '
import hashlib, json, sys
name, path = sys.argv[1], sys.argv[2]
want = sys.stdin.read()
try:
    data = json.load(open(path))
except Exception as e:
    print("Game config not readable (%s): %s" % (path, type(e).__name__)); sys.exit(2)
groups = [g for g in data.get("userGroups", []) if g.get("name") == name]
if not groups:
    print("Game config has no user group named %s: check the file by hand" % name); sys.exit(2)
got = str(groups[0].get("password", ""))
if hashlib.sha256(got.encode()).hexdigest() == hashlib.sha256(want.encode()).hexdigest():
    print("OK: the game config file has the new value for %s." % name); sys.exit(0)
print("The game config file still has another value for %s. The server reads this file, so it must be fixed." % name); sys.exit(1)
' "$NAME" "$DIR/$PASSWORD_CONFIG"
}

# Efter ändring i passwords.env: skapa om containern (en omstart läser inte env-filen igen).
gs_pw_apply() {
  if [ "${MODE:-docker}" = docker ]
  then
    # setsid: if the SSH session drops, the recreate still finishes (no half-stopped server).
    setsid -w bash -c 'cd "$1" && docker compose up -d --force-recreate' _ "$DIR" > /tmp/gs-apply.log 2>&1
    local RC=$?
    if [ "$RC" = 0 ] && docker inspect -f '{{.State.Running}}' "$CONTAINER" 2>/dev/null | grep -q true
    then
      echo "Container recreated and running with the new values."
      return 0
    fi
    echo "The container is NOT running after the recreate (log: /tmp/gs-apply.log). Start it with: gameserver-start"
    return 1
  fi
  gs_restart
}

# Kontroll: har containern det nya värdet? Jämförs med hash, så värdet visas inte.
gs_pw_verify() {
  local KEY=$1 NAME=${2:-} WANT GOT RC=0
  WANT=$(printf '%s' "$(gs_pw_value "$KEY")" | sha256sum | cut -d' ' -f1)
  GOT=$(printf '%s' "$(docker exec "$CONTAINER" printenv "$KEY" 2>/dev/null)" | sha256sum | cut -d' ' -f1)
  if [ -z "$GOT" ] || [ "$GOT" = "$(printf '' | sha256sum | cut -d' ' -f1)" ] || [ "$GOT" = "$(printf '\n' | sha256sum | cut -d' ' -f1)" ]
  then
    echo "Could not read the running container (is it running? try: gameserver-status)."; return 1
  fi
  if [ "$WANT" = "$GOT" ]
  then
    echo "OK: the running container has the new value."
  else
    echo "The running container still has the old value. Restart it with gameserver-restart and check again."
    RC=1
  fi
  if [ -n "$NAME" ] && [ -n "${PASSWORD_CONFIG:-}" ]
  then
    gs_pw_verify_file "$KEY" "$NAME" || RC=1
  fi
  return "$RC"
}

gs_password() {
  [ -f "$SECRETS_PATH" ] || { echo "Missing $SECRETS_PATH"; return 1; }
  local LIST I N K C
  local -a NAMES=() KEYS=()
  LIST=$(gs_pw_list)
  if [ -z "$LIST" ]
  then
    gs_secrets "Did you save? Now run: gameserver-restart"; return
  fi
  while IFS=$'\t' read -r N K
  do
    NAMES+=("$N"); KEYS+=("$K")
  done <<< "$LIST"
  while true
  do
    echo
    echo "=== Passwords for ${TITLE:-$GAME} (values are never shown, except with 's' in a terminal) ==="
    for I in "${!KEYS[@]}"
    do
      local STATE="empty"
      grep -qE "^${KEYS[$I]}=.+" "$SECRETS_PATH" && STATE="set"
      printf '  %s) %-18s %-26s %s\n' "$((I+1))" "${NAMES[$I]}" "${KEYS[$I]}" "$STATE"
    done
    echo "  s) show one value on this screen     e) open the whole file in nano     q) quit"
    [ -t 0 ] || { echo "(not a terminal: list only)"; return 0; }
    read -r -p "Choose: " C || return 0
    case "$C" in
      "" | q | Q) return 0 ;;
      e | E)
        nano "$SECRETS_PATH"
        read -r -p "Recreate the server now so it uses the new values? [y/N] " C || return 0
        case "$C" in y | Y | yes) gs_pw_apply ;; *) echo "Not applied. Run: gameserver-restart" ;; esac
        return 0 ;;
      s | S)
        [ -t 1 ] || { echo "Showing values needs a terminal."; return 1; }
        read -r -p "Number: " C || return 0
        if [[ "$C" =~ ^[0-9]+$ ]] && [ "$C" -ge 1 ] && [ "$C" -le "${#KEYS[@]}" ]
        then
          printf '%s = %s\n' "${KEYS[$((C-1))]}" "$(gs_pw_value "${KEYS[$((C-1))]}")"
        else
          echo "No such number."
        fi
        ;;
      *)
        if [[ "$C" =~ ^[0-9]+$ ]] && [ "$C" -ge 1 ] && [ "$C" -le "${#KEYS[@]}" ]
        then
          I=$((C-1))
          if gs_pw_change "${KEYS[$I]}" "${NAMES[$I]}"
          then
            read -r -p "Recreate the server now so it uses the new value? [y/N] " C || return 0
            case "$C" in
              y | Y | yes) gs_pw_apply && gs_pw_verify "${KEYS[$I]}" "${NAMES[$I]}" ;;
              *) echo "Not applied. Run: gameserver-restart" ;;
            esac
          fi
          return 0
        fi
        echo "Not a choice."
        ;;
    esac
  done
}

# Plockar ut det senaste public-bygget ur steamcmds app_info_print
gs_parse_latest() {
  awk '/"branches"/{b=1} b&&/"public"/{p=1} p&&/"buildid"/{gsub(/"/,"",$2); print $2; exit}'
}

# ---------------------------------------------------------------- docker

gs_docker_start() {
  cd "$DIR" && docker compose up -d && echo "Server starting..."
}

gs_docker_stop() {
  gs_au_forget_revive
  cd "$DIR" && docker compose down && echo "Server stopped."
}

gs_docker_restart() {
  cd "$DIR" || exit 1
  docker compose down || { echo "Could not stop the server. Check: gameserver-status"; return 1; }
  docker compose up -d || { echo "Could not start the server. Check: gameserver-serverlog"; return 1; }
  gs_docker_running || { echo "The server did not come up. Check: gameserver-serverlog"; return 1; }
  echo "Server restarting..."
}

# Alla portar som compose-filen publicerar syns på värden (tomt krav = host-nätverk, då klart direkt)
gs_docker_ports_ok() {
  local P
  for P in $(docker inspect -f '{{range $p, $b := .HostConfig.PortBindings}}{{$p}} {{end}}' "$CONTAINER" 2>/dev/null)
  do
    [ -n "$(docker port "$CONTAINER" "$P" 2>/dev/null)" ] || return 1
  done
  return 0
}

# Väntar (högst GS_START_WAIT sekunder, standard 60) tills containern kör OCH dess portar är publicerade.
# Kör men utan portar: återskapas en gång (--force-recreate). Fortfarande utan portar: "NOT reachable", exit 1.
gs_docker_running() {
  local WAIT="${GS_START_WAIT:-60}" LIM=6 T=0 STATE RECREATED=0
  [ "$WAIT" -lt "$LIM" ] && LIM=0
  while :
  do
    STATE=$(timeout 15 docker inspect -f '{{.State.Status}}' "$CONTAINER" 2>/dev/null)
    if [ "$STATE" = running ]
    then
      gs_docker_ports_ok && return 0
      if [ "$RECREATED" = 0 ] && [ "$T" -ge "$LIM" ]
      then
        RECREATED=1
        echo "The container runs without its published ports; recreating it..."
        (cd "$DIR" && docker compose up -d --force-recreate) > /dev/null 2>&1
        gs_docker_ports_ok && return 0
      fi
    fi
    if [ "$T" -ge "$WAIT" ]
    then
      [ "$STATE" = running ] && echo "The server runs but is NOT reachable: its ports are not published. Check: gameserver-status, and whether another program uses the port."
      return 1
    fi
    sleep 3
    T=$((T + 3))
  done
}

# Startad och nåbar? Docker: gs_docker_running. Native: tjänsten är aktiv.
gs_au_up() {
  if [ "$MODE" = docker ]
  then
    gs_docker_running
  else
    gs_au_running
  fi
}

# Felmeddelande när uppdateringen stannar mitt i. Startar servern igen med filerna som finns på disken
# (uppdateringen räknas inte som klar). Exit 1 alltid.
gs_docker_update_fail() {
  echo "UPDATE FAILED: $1"
  echo "Starting the server again with the files on disk..."
  (cd "$DIR" && docker compose up -d) > /dev/null 2>&1
  if gs_docker_running
  then
    echo "The server is running again. The update was NOT done. Try again later."
  else
    echo "The server is NOT running. Check: gameserver-status, gameserver-serverlog"
  fi
  return 1
}

gs_docker_status() {
  echo "=== Container status ==="
  cd "$DIR" && docker compose ps
  echo
  if [ -n "$GAME_LOG" ]
  then
    echo "=== Last lines from $(basename "$GAME_LOG") ==="
    docker exec "$CONTAINER" tail -n 15 "$GAME_LOG" 2>/dev/null || echo "Log not ready yet"
  else
    echo "=== Last lines from the container log ==="
    docker compose logs --tail 15 2>/dev/null || echo "Log not ready yet"
  fi
  echo
}

gs_docker_serverlog() {
  if [ -n "$GAME_LOG" ]
  then
    # -t bara med terminal, annars avbryts "ssh host serverlog" med "the input device is not a TTY"
    if [ -t 1 ]
    then
      docker exec -t "$CONTAINER" tail -f "$GAME_LOG"
    else
      docker exec "$CONTAINER" tail -f "$GAME_LOG"
    fi
  else
    cd "$DIR" && docker compose logs -f --tail 50
  fi
}

gs_docker_logs() {
  cd "$DIR" && docker compose logs -f --tail 100
}

# Sista N raderna av serverloggen, utan att följa (gameserver-mcp)
gs_docker_taillog() {
  if [ -n "$GAME_LOG" ]
  then
    docker exec "$CONTAINER" tail -n "$1" "$GAME_LOG"
  else
    cd "$DIR" && docker compose logs --no-color --tail "$1"
  fi
}

# Sparmappen som spelet läser: saveDirectory i configen SAVE_CONFIG (relativt DATA_DIR).
# Skriver sökvägen relativt DATA_DIR, t.ex. server/savegame. Kontrollen i update-lxc.sh är samma.
gs_save_rel() {
  python3 -c 'import json, os, sys
cfg, key, rel = sys.argv[1], sys.argv[2], sys.argv[3]
try:
    data = json.load(open(cfg))
except Exception as e:
    sys.stderr.write("cannot read %s (%s)\n" % (rel, type(e).__name__)); sys.exit(2)
sd = data.get(key) if isinstance(data, dict) else None
if not isinstance(sd, str) or not sd:
    # Not in the config: the image default (SAVE_DEFAULT), said out loud
    sd = sys.argv[4] if len(sys.argv) > 4 else ""
    if not sd:
        sys.stderr.write("%s has no %s\n" % (rel, key)); sys.exit(2)
    sys.stderr.write("note: %s has no %s; using the image default %s\n" % (rel, key, sd))
print(os.path.normpath(os.path.join(os.path.dirname(rel), sd)))
' "$DATA_DIR/$SAVE_CONFIG" "$SAVE_KEY" "$SAVE_CONFIG" "${SAVE_DEFAULT:-}"
}

# Tar-filen i backups/ ska öppnas utan fel innan något annat tas bort
gs_backup_verified() {
  tar -tzf "$1" > /dev/null 2>&1
}

# Behåller de 3 nyaste savegame-<stamp>.tar.gz i mappen $1 och tar bort resten.
# Rör bara filer med exakt det namnmönstret. Körs först efter en verifierad backup.
gs_keep_newest_backups() {
  local KEEP=3 N i
  local -a F=()
  shopt -s nullglob
  F=("$1"/savegame-[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]-[0-9][0-9][0-9][0-9][0-9][0-9].tar.gz)
  shopt -u nullglob
  N=${#F[@]}
  for (( i = 0; i < N - KEEP; i++ ))
  do
    rm -f -- "${F[i]}"
  done
}

gs_docker_backup() {
  cd "$DIR" || exit 1
  mkdir -p backups
  local STAMP OUT
  STAMP=$(date +%Y%m%d-%H%M%S)
  OUT="backups/savegame-$STAMP.tar.gz"
  local -a SUBS=()
  if [ -n "${SAVE_CONFIG:-}" ]
  then
    local SAVE_REL
    SAVE_REL=$(gs_save_rel) || { echo "Backup failed: the save folder is not known (see above). Nothing saved."; return 1; }
    if [ -z "$(find "$DATA_DIR/$SAVE_REL" -type f 2>/dev/null | head -n1)" ]
    then
      echo "Backup failed: no world found in $DIR/$DATA_DIR/$SAVE_REL. Nothing saved."; return 1
    fi
    SUBS=("$SAVE_REL" "$SAVE_CONFIG")
    tar -czf "$OUT" -C "$DATA_DIR" "${SUBS[@]}" 2>/dev/null || { echo "Backup failed"; return 1; }
    gs_backup_verified "$OUT" || { echo "Backup failed: $OUT did not verify. Nothing removed."; return 1; }
    gs_keep_newest_backups backups
    echo "Backup saved: $DIR/$OUT"
    return 0
  fi
  read -ra SUBS <<< "$SAVE_SUB"
  if tar -czf "$OUT" -C "$DATA_DIR" "${SUBS[@]}" 2>/dev/null || tar -czf "$OUT" "$DATA_DIR"
  then
    gs_backup_verified "$OUT" || { echo "Backup failed: $OUT did not verify. Nothing removed."; return 1; }
    gs_keep_newest_backups backups
    echo "Backup saved: $DIR/$OUT"
  else
    echo "Backup failed"
    return 1
  fi
}

gs_docker_find_steamcmd() {
  SC=$(docker exec "$CONTAINER" sh -c 'command -v steamcmd || ls /home/steam/steamcmd/steamcmd.sh 2>/dev/null' 2>/dev/null | head -n1)
}

gs_docker_run_steam() {
  local PLAT=()
  if [ -n "$FORCE_PLATFORM" ]
  then
    PLAT=(+@sSteamCmdForcePlatformType "$FORCE_PLATFORM")
  fi
  docker exec -u steam "$CONTAINER" "$SC" "${PLAT[@]}" +force_install_dir "$INSTALL_DIR" +login anonymous +app_update "$APP_ID" "$@" +quit
}

gs_docker_versions() {
  local M="$INSTALL_DIR/steamapps/appmanifest_${APP_ID}.acf"
  local IMG INST UPD LATEST
  IMG=$(docker inspect --format='{{.Config.Image}}' "$CONTAINER" 2>/dev/null)
  echo "=== Versions ==="
  echo "Docker image: $IMG"
  echo -n "Image created: "
  docker image inspect "$IMG" --format='{{.Created}}' 2>/dev/null | cut -d'T' -f1
  if [ -z "$APP_ID" ]
  then
    echo
    echo "The image updates the game itself; run 'gameserver-update' to pull a newer image."
    return 0
  fi
  echo
  echo "Game (app $APP_ID):"
  INST=$(docker exec "$CONTAINER" sh -c "grep -m1 '\"buildid\"' $M" 2>/dev/null | grep -oE '[0-9]+')
  UPD=$(docker exec "$CONTAINER" sh -c "grep -m1 '\"LastUpdated\"' $M" 2>/dev/null | grep -oE '[0-9]+')
  echo "  Installed build: ${INST:-unknown}"
  if [ -n "$UPD" ]
  then
    echo "  Installed updated: $(date -d @"$UPD" '+%Y-%m-%d %H:%M')"
  fi
  gs_docker_find_steamcmd
  if [ -n "$SC" ]
  then
    LATEST=$(docker exec "$CONTAINER" "$SC" +login anonymous +app_info_update 1 +app_info_print "$APP_ID" +quit 2>/dev/null | gs_parse_latest)
    gs_print_compare "$INST" "$LATEST"
  else
    echo "  Latest build:    steamcmd not found in container"
  fi
  if [ -n "$PROTON_DIR" ]
  then
    echo
    echo "Proton version:"
    docker exec "$CONTAINER" sh -c "cat '$PROTON_DIR/version' 2>/dev/null || ls '$PROTON_DIR' | head -n 5"
  fi
}

gs_print_compare() {
  echo "  Latest build:    ${2:-unknown}"
  if [ -n "$1" ] && [ -n "$2" ]
  then
    if [ "$1" = "$2" ]
    then
      echo "  Status: up to date"
    else
      echo "  Status: UPDATE AVAILABLE"
    fi
  fi
}

gs_docker_update() {
  cd "$DIR" || exit 1
  local M="$INSTALL_DIR/steamapps/appmanifest_${APP_ID}.acf"
  echo "Backing up savegame..."
  gs_docker_backup || { echo "Backup failed, aborting update."; exit 1; }
  echo "Updating image..."
  # Ingen ändring på servern än: avbryt utan att starta om något
  docker compose pull || { echo "UPDATE FAILED: image pull failed. The server was not changed."; exit 1; }
  docker compose up -d || { gs_docker_update_fail "could not start the new container"; exit 1; }
  if [ -z "$APP_ID" ]
  then
    echo "Restarting server (the image updates the game files on start)..."
    docker compose restart || { gs_docker_update_fail "restart failed"; exit 1; }
    gs_docker_running || { gs_docker_update_fail "the server is not running after the restart"; exit 1; }
    echo "Done."
    gs_docker_versions
    return 0
  fi
  gs_docker_find_steamcmd
  if [ -z "$SC" ]
  then
    gs_docker_update_fail "steamcmd not found in container"
    exit 1
  fi
  echo "Updating game files..."
  if ! gs_docker_run_steam
  then
    echo "Update failed, moving appmanifest aside and validating..."
    docker exec -u steam "$CONTAINER" mv -f "$M" "$M.old"
    gs_docker_run_steam validate || { gs_docker_update_fail "game files could not be updated"; exit 1; }
  fi
  echo "Restarting server..."
  docker compose restart || { gs_docker_update_fail "restart failed"; exit 1; }
  gs_docker_running || { gs_docker_update_fail "the server is not running after the restart"; exit 1; }
  echo "Done."
  gs_docker_versions
}

# ---------------------------------------------------------------- native

gs_native_taillog() {
  if [ -n "$GAME_LOG" ] && [ -f "$GAME_LOG" ]
  then
    tail -n "$1" "$GAME_LOG"
  else
    journalctl -u "$SERVICE" -n "$1" --no-pager
  fi
}

gs_native_start() {
  systemctl start "$SERVICE" && echo "Server starting..."
}

gs_native_stop() {
  gs_au_forget_revive
  systemctl stop "$SERVICE" && echo "Server stopped."
}

gs_native_restart() {
  systemctl restart "$SERVICE" && echo "Server restarting..."
}

gs_native_status() {
  echo "=== Service status ==="
  systemctl status "$SERVICE" --no-pager -n 0 2>&1 | head -n 12
  echo
  echo "=== Last log lines ==="
  gs_native_taillog 15
  echo
}

gs_native_serverlog() {
  if [ -n "$GAME_LOG" ] && [ -f "$GAME_LOG" ]
  then
    tail -f "$GAME_LOG"
  else
    journalctl -u "$SERVICE" -n 50 -f
  fi
}

gs_native_logs() {
  journalctl -u "$SERVICE" -n 100 -f
}

gs_native_backup() {
  mkdir -p "$DIR/backups"
  local STAMP OUT
  STAMP=$(date +%Y%m%d-%H%M%S)
  OUT="$DIR/backups/savegame-$STAMP.tar.gz"
  if tar -czf "$OUT" -C "$(dirname "$SAVE_PATH")" "$(basename "$SAVE_PATH")" && gs_backup_verified "$OUT"
  then
    gs_keep_newest_backups "$DIR/backups"
    echo "Backup saved: $OUT"
  else
    echo "Backup failed"
    return 1
  fi
}

gs_native_run_steam() {
  local PLAT=()
  if [ -n "$FORCE_PLATFORM" ]
  then
    PLAT=(+@sSteamCmdForcePlatformType "$FORCE_PLATFORM")
  fi
  runuser -u "$RUN_USER" -- "$STEAMCMD" "${PLAT[@]}" +force_install_dir "$INSTALL_DIR" +login anonymous +app_update "$APP_ID" "$@" +quit
}

gs_native_versions() {
  local M="$INSTALL_DIR/steamapps/appmanifest_${APP_ID}.acf"
  local INST UPD LATEST
  echo "=== Versions ==="
  echo "Service: $SERVICE ($(systemctl is-active "$SERVICE" 2>/dev/null))"
  echo
  echo "Game (app $APP_ID):"
  INST=$(grep -m1 '"buildid"' "$M" 2>/dev/null | grep -oE '[0-9]+')
  UPD=$(grep -m1 '"LastUpdated"' "$M" 2>/dev/null | grep -oE '[0-9]+')
  echo "  Installed build: ${INST:-unknown}"
  if [ -n "$UPD" ]
  then
    echo "  Installed updated: $(date -d @"$UPD" '+%Y-%m-%d %H:%M')"
  fi
  if command -v "$STEAMCMD" > /dev/null 2>&1
  then
    LATEST=$(runuser -u "$RUN_USER" -- "$STEAMCMD" +login anonymous +app_info_update 1 +app_info_print "$APP_ID" +quit 2>/dev/null | gs_parse_latest)
    gs_print_compare "$INST" "$LATEST"
  else
    echo "  Latest build:    steamcmd not found ($STEAMCMD)"
  fi
  if [ -n "$PROTON_DIR" ]
  then
    echo
    echo "Proton version:"
    cat "$PROTON_DIR/version" 2>/dev/null || ls "$PROTON_DIR" 2>/dev/null | head -n 5
  fi
}

gs_native_update() {
  local M="$INSTALL_DIR/steamapps/appmanifest_${APP_ID}.acf"
  local WAS
  echo "Backing up savegame..."
  gs_native_backup || { echo "Backup failed, aborting update."; exit 1; }
  WAS=$(systemctl is-active "$SERVICE" 2>/dev/null)
  echo "Stopping server..."
  systemctl stop "$SERVICE"
  echo "Updating game files..."
  if ! gs_native_run_steam
  then
    echo "Update failed, moving appmanifest aside and validating..."
    mv -f "$M" "$M.old"
    if ! gs_native_run_steam validate
    then
      echo "Update failed again"
      if [ "$WAS" = "active" ]
      then
        echo "Starting the server on the old files..."
        systemctl start "$SERVICE"
      fi
      exit 1
    fi
  fi
  if [ "$WAS" = "active" ]
  then
    echo "Starting server..."
    if ! systemctl start "$SERVICE" || ! sleep 3 || ! systemctl is-active --quiet "$SERVICE"
    then
      echo "UPDATE FAILED: the server did not start after the update. Check: gameserver-serverlog"
      exit 1
    fi
  fi
  echo "Done."
  gs_native_versions
}

# ---------------------------------------------------------------- auto-update
# Inställningar i /etc/gameserver-autoupdate.conf, tillstånd i /var/lib/gameserver.
# En systemd-timer kör "gameserver-auto-update run" varje minut när auto-update är på (bara om servern körs):
#   - var CHECK_EVERY:e minut letas efter en ny image / nytt Steam-bygge / ny Minecraft-version
#   - finns en uppdatering körs "update" direkt (om UPDATE_WHEN_ONLINE=on), annars när
#     servern har varit tom i IDLE_MINUTES minuter.
# Spelspecifikt i /etc/gameserver.conf: PLAYER_QUERY (a2s:PORT[,PORT] | udp:PORT[,PORT] | minecraft | tomt),
# CHECK_APP_ID (Steam-app för att se nya byggen, tomt = bara image) och VERSION_CHECK (minecraft).

AU_CONF=/etc/gameserver-autoupdate.conf
AU_STATE_DIR=/var/lib/gameserver
AU_STATE="$AU_STATE_DIR/auto-update.state"
AU_LOG=/var/log/gameserver-autoupdate.log
AU_QUERY=/usr/local/lib/gameserver/gsquery.py
# Paket per minut till spelets UDP-portar som räknas som "någon är inne" (för PLAYER_QUERY=udp:).
# Valt lågt med marginal: image-skriptet i lloesche/valheim-server-docker räknar som upptaget över
# IDLE_DATAGRAM_MAX_COUNT=30 datagram på IDLE_DATAGRAM_WINDOW=3 s (= 600/min). 10/min tål några stray-paket.
AU_UDP_BUSY=10
# Misslyckad uppdatering: nytt försök efter 60, 120 min; ge upp efter 3 försök tills en nyare version kommer
AU_MAX_TRIES=3
AU_RETRY_MIN=60

gs_au_load() {
  AUTO_UPDATE=on
  UPDATE_WHEN_ONLINE=off
  IDLE_MINUTES=10
  CHECK_EVERY=30
  if [ -f "$AU_CONF" ]
  then
    . "$AU_CONF"
  fi
  IDLE_SINCE=
  LAST_CHECK=0
  PENDING=
  LAST_TRY=
  LAST_RESULT=
  AU_FAILS=0
  NEXT_TRY=0
  REVIVE=0
  REVIVE_N=0
  NEXT_REVIVE=0
  PKTS_LAST=
  if [ -f "$AU_STATE" ]
  then
    . "$AU_STATE"
  fi
}

gs_au_save_conf() {
  cat > "$AU_CONF" <<AUEOF
# Auto-update settings. Change them with: gameserver-auto-update
AUTO_UPDATE=$AUTO_UPDATE
UPDATE_WHEN_ONLINE=$UPDATE_WHEN_ONLINE
IDLE_MINUTES=$IDLE_MINUTES
CHECK_EVERY=$CHECK_EVERY
AUEOF
}

gs_au_save_state() {
  mkdir -p "$AU_STATE_DIR"
  cat > "$AU_STATE" <<AUEOF
IDLE_SINCE=$IDLE_SINCE
LAST_CHECK=$LAST_CHECK
PENDING='$PENDING'
LAST_TRY='$LAST_TRY'
PKTS_LAST='$PKTS_LAST'
LAST_RESULT='$LAST_RESULT'
AU_FAILS=$AU_FAILS
NEXT_TRY=$NEXT_TRY
REVIVE=$REVIVE
REVIVE_N=$REVIVE_N
NEXT_REVIVE=$NEXT_REVIVE
AUEOF
}

gs_au_log() {
  echo "$(date '+%Y-%m-%d %H:%M:%S') $*" >> "$AU_LOG"
}

# Adress som spelets query-port nås på från LXC:n
gs_au_host() {
  local IP=
  if [ "$MODE" = docker ]
  then
    IP=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$CONTAINER" 2>/dev/null)
  fi
  echo "${IP:-127.0.0.1}"
}

# Skriver ut antal spelare online, eller inget om det inte går att avgöra
gs_au_players() {
  case "$PLAYER_QUERY" in
    a2s:*)
      python3 "$AU_QUERY" a2s "$(gs_au_host)" "${PLAYER_QUERY#a2s:}" 2>/dev/null
      ;;
    minecraft)
      docker exec "$CONTAINER" rcon-cli list 2>/dev/null | grep -oE 'There are [0-9]+' | grep -oE '[0-9]+'
      ;;
  esac
}

# PLAYER_QUERY=udp:PORT[,PORT] (servrar som inte är publika, t.ex. Valheim med SERVER_PUBLIC=false,
# svarar inte på A2S). Räknar UDP-paket till portarna i iptables raw-tabellen mellan två kollar.
# Sätter UDP_P till 0 (högst AU_UDP_BUSY paket sedan förra kollen: tomt eller några stray-paket),
# 1 (fler: någon är inne) eller tomt (går inte att avgöra, t.ex. första kollen, ingen iptables
# eller en omstart som nollställt räknaren). Tomt väntar alltid.
gs_au_udp_players() {
  local PORTS="$1" CUR
  UDP_P=
  command -v iptables > /dev/null 2>&1 || return 0
  local RULE=(-p udp -m multiport --dports "$PORTS" -m comment --comment gameserver-autoupdate -j RETURN)
  if ! iptables -t raw -C PREROUTING "${RULE[@]}" > /dev/null 2>&1
  then
    iptables -t raw -I PREROUTING "${RULE[@]}" > /dev/null 2>&1 || return 0
    PKTS_LAST=
    return 0
  fi
  CUR=$(iptables -t raw -nvxL PREROUTING 2>/dev/null | awk '/gameserver-autoupdate/ {print $1; exit}')
  if [ -z "$CUR" ] || [ -z "$PKTS_LAST" ] || [ "$CUR" -lt "$PKTS_LAST" ]
  then
    PKTS_LAST=$CUR
    return 0
  fi
  if [ $((CUR - PKTS_LAST)) -le "$AU_UDP_BUSY" ]
  then
    UDP_P=0
  else
    UDP_P=1
  fi
  PKTS_LAST=$CUR
}

gs_au_running() {
  if [ "$MODE" = docker ]
  then
    # timeout: a hung docker daemon must not hang the auto-update timer
    [ "$(timeout 15 docker inspect -f '{{.State.Running}}' "$CONTAINER" 2>/dev/null)" = true ]
  else
    systemctl is-active --quiet "$SERVICE"
  fi
}

# Installerat Steam-bygge (från appmanifest i spelets mappar)
gs_au_installed_build() {
  local M
  M=$(find "$DIR" "$INSTALL_DIR" -maxdepth 6 -name "appmanifest_${CHECK_APP_ID}.acf" 2>/dev/null | head -n1)
  if [ -n "$M" ]
  then
    grep -m1 '"buildid"' "$M" | grep -oE '[0-9]+'
  elif [ "$MODE" = docker ]
  then
    docker exec "$CONTAINER" sh -c "grep -m1 '\"buildid\"' $INSTALL_DIR/steamapps/appmanifest_${CHECK_APP_ID}.acf" 2>/dev/null | grep -oE '[0-9]+'
  fi
}

# Sätter PENDING till en beskrivning av uppdateringen som finns, annars tomt
gs_au_check() {
  local IMG OLD NEW INST LATEST
  PENDING=
  if [ "$MODE" = docker ]
  then
    IMG=$(docker inspect -f '{{.Config.Image}}' "$CONTAINER" 2>/dev/null)
    OLD=$(docker inspect -f '{{.Image}}' "$CONTAINER" 2>/dev/null)
    if [ -n "$IMG" ] && (cd "$DIR" && docker compose pull -q) > /dev/null 2>&1
    then
      NEW=$(docker image inspect -f '{{.Id}}' "$IMG" 2>/dev/null)
      if [ -n "$NEW" ] && [ -n "$OLD" ] && [ "$NEW" != "$OLD" ]
      then
        PENDING="image:${NEW:7:12}"
        return 0
      fi
    fi
  fi
  if [ -n "$CHECK_APP_ID" ]
  then
    INST=$(gs_au_installed_build)
    LATEST=$(python3 "$AU_QUERY" steam-latest "$CHECK_APP_ID" 2>/dev/null)
    if [ -n "$INST" ] && [ -n "$LATEST" ] && [ "$INST" != "$LATEST" ]
    then
      PENDING="build:$LATEST"
      return 0
    fi
  fi
  if [ "$VERSION_CHECK" = minecraft ]
  then
    INST=$(docker exec "$CONTAINER" mc-monitor status 2>/dev/null | grep -oE 'version=[^ ]+' | cut -d= -f2)
    LATEST=$(python3 "$AU_QUERY" mc-latest 2>/dev/null)
    if [ -n "$INST" ] && [ -n "$LATEST" ] && [ "$INST" != "$LATEST" ]
    then
      PENDING="minecraft:$LATEST"
    fi
  fi
}

# Körs av systemd-timern varje minut
gs_au_run() {
  local NOW P
  exec 9> /run/gameserver-autoupdate.lock
  flock -n 9 || return 0
  gs_au_load
  [ "$AUTO_UPDATE" = on ] || return 0
  NOW=$(date +%s)

  # En stoppad server lämnas i fred (update skulle starta den), utom när en misslyckad uppdatering
  # lämnade den nedstängd (REVIVE=1). Den som stoppade den själv har REVIVE=0 (gameserver-stop).
  if ! gs_au_running
  then
    IDLE_SINCE=
    PKTS_LAST=
    if [ "$REVIVE" = 1 ] && [ "$NOW" -ge "$NEXT_REVIVE" ]
    then
      gs_au_revive
    fi
    gs_au_save_state
    return 0
  fi
  REVIVE=0

  # Håll koll på hur länge servern har varit tom
  case "$PLAYER_QUERY" in
    udp:*) gs_au_udp_players "${PLAYER_QUERY#udp:}"; P=$UDP_P ;;
    *) P=$(gs_au_players) ;;
  esac
  if [ "$P" = 0 ]
  then
    IDLE_SINCE=${IDLE_SINCE:-$NOW}
  else
    IDLE_SINCE=
  fi

  if [ $((NOW - LAST_CHECK)) -ge $((CHECK_EVERY * 60)) ]
  then
    LAST_CHECK=$NOW
    gs_au_check
    if [ -n "$PENDING" ] && [ "$PENDING" = "$LAST_TRY" ] && { [ "$LAST_RESULT" != fail ] || [ "$AU_FAILS" -ge "$AU_MAX_TRIES" ] || [ "$NOW" -lt "$NEXT_TRY" ]; }
    then
      # Redan körd: gått igenom, eller misslyckad och väntar på nästa försök, eller ger upp (max AU_MAX_TRIES)
      PENDING=
    elif [ -n "$PENDING" ]
    then
      gs_au_log "Update available ($PENDING)"
      if [ "$UPDATE_WHEN_ONLINE" != on ] && [ -z "$P" ]
      then
        gs_au_log "Update waiting: cannot read the player count (PLAYER_QUERY='$PLAYER_QUERY')"
      fi
    fi
  fi

  if [ -n "$PENDING" ]
  then
    if [ "$UPDATE_WHEN_ONLINE" = on ]
    then
      gs_au_log "Updating now ($PENDING, players online: ${P:-unknown})"
    elif [ -n "$IDLE_SINCE" ] && [ $((NOW - IDLE_SINCE)) -ge $((IDLE_MINUTES * 60)) ]
    then
      gs_au_log "Updating ($PENDING): no players for $(( (NOW - IDLE_SINCE) / 60 )) min"
    else
      gs_au_save_state
      return 0
    fi
    [ "$PENDING" != "$LAST_TRY" ] && AU_FAILS=0
    LAST_TRY=$PENDING
    PENDING=
    gs_au_save_state
    if (gs_update) >> "$AU_LOG" 2>&1
    then
      gs_au_log "Update finished"
      LAST_RESULT=ok
      AU_FAILS=0
      NEXT_TRY=0
    else
      AU_FAILS=$((AU_FAILS + 1))
      LAST_RESULT=fail
      if [ "$AU_FAILS" -ge "$AU_MAX_TRIES" ]
      then
        gs_au_log "Update FAILED $AU_FAILS times for $LAST_TRY: giving up until a newer version. Run gameserver-update by hand and read gameserver-serverlog."
      else
        NEXT_TRY=$((NOW + AU_RETRY_MIN * 60 * AU_FAILS))
        gs_au_log "Update FAILED (attempt $AU_FAILS of $AU_MAX_TRIES), see the lines above. Next try after $(date -d "@$NEXT_TRY" '+%H:%M')."
      fi
      if ! gs_au_up
      then
        REVIVE=1
        REVIVE_N=0
        NEXT_REVIVE=$NOW
        gs_au_log "The server is stopped after the failed update; the timer will start it again."
      fi
    fi
    IDLE_SINCE=
  fi
  gs_au_save_state
}

# Startar om servern efter en misslyckad uppdatering (högst AU_MAX_TRIES försök, ett i timmen)
gs_au_revive() {
  REVIVE_N=$((REVIVE_N + 1))
  NEXT_REVIVE=$(( $(date +%s) + 3600 ))
  if (gs_start) >> "$AU_LOG" 2>&1 && gs_au_up
  then
    gs_au_log "Server started again after the failed update."
    REVIVE=0
  elif [ "$REVIVE_N" -ge "$AU_MAX_TRIES" ]
  then
    gs_au_log "Could not start the server after the failed update ($REVIVE_N tries): giving up. Start it by hand with gameserver-start, then read gameserver-serverlog."
    REVIVE=0
  else
    gs_au_log "Could not start the server (try $REVIVE_N of $AU_MAX_TRIES); next try in 60 min."
  fi
  gs_au_save_state
}

# Kallas av gameserver-stop: en stopp som någon gjort själv ska inte ångras av timern
gs_au_forget_revive() {
  gs_au_load
  REVIVE=0
  gs_au_save_state
}

gs_au_timer() {
  if [ "$AUTO_UPDATE" = on ]
  then
    systemctl enable --now gameserver-autoupdate.timer > /dev/null 2>&1
  else
    systemctl disable --now gameserver-autoupdate.timer > /dev/null 2>&1
  fi
}

gs_au_status() {
  gs_au_load
  echo "=== Auto-update ==="
  echo "  Auto-update:                  $AUTO_UPDATE"
  echo "  Update while players online:  $UPDATE_WHEN_ONLINE"
  if [ "$UPDATE_WHEN_ONLINE" != on ]
  then
    echo "  Update after empty for:       $IDLE_MINUTES min"
  fi
  echo "  Checks for updates every:     $CHECK_EVERY min"
  if [ -n "$PENDING" ]
  then
    echo "  Waiting update:               $PENDING"
  fi
  echo "  Log:                          $AU_LOG"
}

# Svarar ja/nej, standard nej
gs_au_yes() {
  local A
  read -r -p "$1 [y/N]: " A
  case "$A" in y | Y | yes | YES | j | J | ja | JA) return 0 ;; *) return 1 ;; esac
}

gs_au_toggle() {
  if [ "${!1}" = on ]
  then
    printf -v "$1" off
  else
    printf -v "$1" on
  fi
}

gs_autoupdate() {
  local A
  case "${1:-}" in
    run) gs_au_run; return ;;
    status) gs_au_status; return ;;
    log) tail -n 50 "$AU_LOG" 2>/dev/null || echo "No auto-update log yet."; return ;;
    on | off)
      gs_au_load
      AUTO_UPDATE=$1
      gs_au_save_conf
      gs_au_timer
      gs_au_status
      return
      ;;
    "") ;;
    *) echo "Usage: gameserver-auto-update [on|off|status|log]"; return 1 ;;
  esac

  gs_au_status
  echo

  # Fråga 1: auto-update på/av
  if [ "$AUTO_UPDATE" = on ]
  then
    gs_au_yes "1) Auto-update is ON. Switch it OFF?" && gs_au_toggle AUTO_UPDATE
  else
    gs_au_yes "1) Auto-update is OFF. Switch it ON?" && gs_au_toggle AUTO_UPDATE
  fi

  # Fråga 2: uppdatera även när spelare är online
  if [ "$UPDATE_WHEN_ONLINE" = on ]
  then
    gs_au_yes "2) Update even if players are online is ON. Switch it OFF (wait until the server is empty)?" && gs_au_toggle UPDATE_WHEN_ONLINE
  else
    gs_au_yes "2) Update even if players are online is OFF. Switch it ON?" && gs_au_toggle UPDATE_WHEN_ONLINE
  fi

  # Fråga 3: bara när vi väntar på att servern ska bli tom
  if [ "$UPDATE_WHEN_ONLINE" != on ]
  then
    while true
    do
      read -r -p "3) Update after how many minutes with no players online? [$IDLE_MINUTES]: " A
      A=${A:-$IDLE_MINUTES}
      if [[ "$A" =~ ^[0-9]+$ ]]
      then
        IDLE_MINUTES=$((10#$A))
        break
      fi
      echo "  Enter a number of minutes (0 = as soon as the server is empty)."
    done
  fi

  gs_au_save_conf
  gs_au_timer
  echo
  gs_au_status
  if [ "$AUTO_UPDATE" = on ] && [ "$UPDATE_WHEN_ONLINE" != on ] && [ -z "$PLAYER_QUERY" ]
  then
    echo
    echo "Note: this game has no player check (PLAYER_QUERY is empty in $CONF),"
    echo "so updates only run if 'Update even if players are online' is ON."
  fi
}

# ---------------------------------------------------------------- hjälp

# Alla kommandon som installeras i /usr/local/bin (namn|argument|beskrivning|exempel).
# Alla börjar med "gameserver-" så att de aldrig krockar med systemets kommandon eller med dem som
# community-scripts-helpern installerar (t.ex. dess /usr/bin/update). Skriv gameserver- och tryck Tab.
GS_COMMANDS=(
  "gameserver-status||server status + last lines from the server log|gameserver-status"
  "gameserver-serverlog||live tail of the server log (Ctrl+C to quit)|gameserver-serverlog"
  "gameserver-start||start the game server|gameserver-start"
  "gameserver-stop||stop the game server|gameserver-stop"
  "gameserver-restart||restart the game server|gameserver-restart"
  "gameserver-update||backup, update the game (image/files), restart|gameserver-update"
  "gameserver-versions||installed vs latest game version|gameserver-versions"
  "gameserver-backup||backup of the savegame to DIR/backups|gameserver-backup"
  "gameserver-password||menu: list password fields, set one (typed twice), show one, or open the file (also: password, passwords, gameserver-passwords)|gameserver-password"
  "gameserver-logs||live container/system logs|gameserver-logs"
  "gameserver-auto-update|[on|off|status|log]|automatic game updates; no argument = asks 3 questions|gameserver-auto-update status"
  "gameserver-update-lxc|[--dry-run|--force|--rollback [DIR]|--help]|update these commands from the Git repository, data is kept|gameserver-update-lxc --dry-run"
  "gameserver-check||check for command conflicts and startup-file problems|gameserver-check"
  "gameserver-mcp|[setup|serve|test]|MCP server for AI assistants (Claude, ...); no argument = how to connect|gameserver-mcp"
  "gameserver-portainer|[enable|status|disable] [--secret]|Portainer agent on port 9001: lists this LXC's Docker containers in Portainer; no argument = status; --secret adds a secret|gameserver-portainer enable"
  "gameserver-help|[--full]|this list; --full adds arguments and examples (also: lxc-gameserver-help)|gameserver-help --full"
)

# Namn från äldre versioner (utan prefix). Installern tar bort dem om de är våra egna stubbar.
GS_OLD_COMMANDS="start stop restart status serverlog logs update update-game versions backup lösenord auto-update update-lxc server-check server-help enshrouded-help"

gs_command_names() {
  local E
  for E in "${GS_COMMANDS[@]}"
  do
    echo "${E%%|*}"
  done
  echo gameserver-passwords
  echo lxc-gameserver-help
}

gs_help() {
  local E NAME REST ARGS DESC EX
  echo
  echo "=== ${GAME^} commands ($MODE) ==="
  for E in "${GS_COMMANDS[@]}"
  do
    NAME=${E%%|*}; REST=${E#*|}
    ARGS=${REST%%|*}; REST=${REST#*|}
    DESC=${REST%%|*}; EX=${REST#*|}
    if [ "${1:-}" = --full ]
    then
      printf '  %-22s %s\n' "$NAME" "$DESC"
      [ -n "$ARGS" ] && printf '  %-22s   arguments: %s\n' "" "$ARGS"
      printf '  %-22s   example:   %s\n' "" "$EX"
    else
      printf '  %-22s - %s\n' "$NAME" "$DESC"
    fi
  done
  echo "  Type gameserver- and press Tab to see them all."
  echo "  AI assistant (Claude, Cursor, ...): run gameserver-mcp to see how to connect it."
  echo
}

# ---------------------------------------------------------------- MCP (AI-assistenter)

GS_MCP_SERVER=/usr/local/lib/gameserver/mcp-server.py

# gameserver-mcp [setup|serve|test]. Utan argument: instruktioner i en terminal, annars server
# (så att "ssh host gameserver-mcp" också fungerar).
gs_mcp() {
  local A=${1:-}
  if [ -z "$A" ]
  then
    if [ -t 0 ] && [ -t 1 ]
    then
      A=setup
    else
      A=serve
    fi
  fi
  case "$A" in
    serve) exec python3 "$GS_MCP_SERVER" ;;
    setup) gs_mcp_setup ;;
    test) gs_mcp_test ;;
    -h | --help | help) echo "Usage: gameserver-mcp [setup|serve|test]   (no argument in a terminal = setup)" ;;
    *) echo "Usage: gameserver-mcp [setup|serve|test]"; return 1 ;;
  esac
}

gs_mcp_ip() {
  local IP
  IP=$(hostname -I 2>/dev/null | awk '{print $1}')
  echo "${IP:-<lxc-ip>}"
}

# Instruktioner för att lägga till MCP-servern i en AI-klient
gs_mcp_setup() {
  local IP NAME
  IP=$(gs_mcp_ip)
  NAME=$(hostname 2>/dev/null)
  case "$NAME" in gameserver-*) ;; *) NAME=gameserver-$GAME ;; esac
  echo
  echo "=== Connect an AI assistant to this server (MCP), 3 steps ==="
  echo "The assistant starts 'gameserver-mcp serve' over SSH. No open port. Passwords are never sent."
  echo "Replace PASTE_THE_LINE_HERE in step 2 with the line from step 1."
  echo
  echo "STEP 1 - in Terminal on your computer: make a key and print it"
  echo "     ssh-keygen -t ed25519 -f ~/.ssh/gameserver -N \"\""
  echo "     cat ~/.ssh/gameserver.pub"
  echo
  echo "STEP 2 - in the Proxmox web console for this container (not SSH; no password needed):"
  echo "     mkdir -p /root/.ssh && chmod 700 /root/.ssh"
  echo "     echo 'PASTE_THE_LINE_HERE' >> /root/.ssh/authorized_keys && chmod 600 /root/.ssh/authorized_keys"
  if ! systemctl is-active --quiet ssh 2>/dev/null && ! systemctl is-active --quiet sshd 2>/dev/null
  then
    echo "     No SSH server runs here yet. Start one in the same console:"
    echo "     apt-get install -y openssh-server && systemctl enable --now ssh"
  fi
  echo
  echo "STEP 3 - in Terminal on your computer: add it to your AI client, then test"
  echo "     Claude Code:  claude mcp add $NAME -- ssh -i ~/.ssh/gameserver -o IdentitiesOnly=yes -T root@$IP gameserver-mcp serve"
  echo "     Other clients (JSON config): {\"mcpServers\": {\"$NAME\": {\"command\": \"ssh\", \"args\": [\"-i\", \"~/.ssh/gameserver\", \"-o\", \"IdentitiesOnly=yes\", \"-T\", \"root@$IP\", \"gameserver-mcp\", \"serve\"]}}}"
  echo "     Test (prints JSON, no password):  ssh -i ~/.ssh/gameserver -T root@$IP gameserver-mcp test"
  if [ -f /opt/mcp/docker-compose.yml ]
  then
    echo
    echo "Also running: the optional filesystem MCP container (no authentication, LAN only): http://$IP:8000/mcp"
  fi
}

# Startar servern lokalt: initialize, tools/list och ett run_code-anrop (status)
gs_mcp_test() {
  local OUT
  OUT=$(printf '%s\n' \
    '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"gameserver-mcp-test","version":"1"}}}' \
    '{"jsonrpc":"2.0","method":"notifications/initialized"}' \
    '{"jsonrpc":"2.0","id":2,"method":"tools/list"}' \
    '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"run_code","arguments":{"code":"print(gs.players())"}}}' \
    | python3 "$GS_MCP_SERVER" 2>/dev/null)
  if [ "$(echo "$OUT" | grep -c '"result"')" = 3 ]
  then
    echo "$OUT" | python3 -c 'import json,sys
r=[json.loads(l) for l in sys.stdin]
print("gameserver-mcp OK: %s %s, protocol %s, %d tools" % (r[0]["result"]["serverInfo"]["name"], r[0]["result"]["serverInfo"]["version"], r[0]["result"]["protocolVersion"], len(r[1]["result"]["tools"])))
print("tools: " + ", ".join(t["name"] for t in r[1]["result"]["tools"]))
print("run_code: " + r[2]["result"]["content"][0]["text"])'
    return 0
  fi
  echo "gameserver-mcp test FAILED:"
  echo "$OUT"
  return 1
}

# ---------------------------------------------------------------- Portainer-agent
# Lägger till en Portainer-agent (port 9001) som en EGEN compose-fil i /opt/portainer-agent.
# Spelets docker-compose.yml och spelcontainrarna rörs inte, så spelet startar inte om.
# Utan hemlighet (standard) går agenten att lägga till direkt i Portainer. Den binds då till den
# första Portainer-server som ansluter, så port 9001 ska bara vara nåbar i hemnätet.
# Med "enable --secret" skapas en AGENT_SECRET i $GS_PT_DIR/.env (läsbar bara för root). Den visas
# en gång och måste då också vara satt på Portainer-servern. Den finns aldrig i repot eller i rutan.

GS_PT_DIR=/opt/portainer-agent
GS_PT_PORT=9001

gs_pt_ip() {
  local IP
  IP=$(hostname -I 2>/dev/null | awk '{print $1}')
  echo "${IP:-<lxc-ip>}"
}

# Porten används av en annan container (t.ex. community-scripts-helperns Portainer-agent)?
gs_pt_other_on_port() {
  docker ps --format '{{.Names}}|{{.Ports}}' 2>/dev/null \
    | awk -F'|' -v p=":${GS_PT_PORT}->" -v me=portainer-agent 'index($2, p) && $1 != me {print $1; exit}'
}

# Skriver compose-filen. env_file bara om det finns en .env (med hemlighet)
gs_pt_write_compose() {
  mkdir -p "$GS_PT_DIR"
  {
    cat <<'PTEOF'
name: portainer-agent
services:
  portainer-agent:
    image: portainer/agent:lts
    container_name: portainer-agent
    restart: unless-stopped
    ports:
      - "9001:9001"
PTEOF
    if [ -f "$GS_PT_DIR/.env" ]
    then
      echo "    env_file:"
      echo "      - .env"
    fi
    cat <<'PTEOF'
    volumes:
      - /var/run/docker.sock:/var/run/docker.sock
      - /var/lib/docker/volumes:/var/lib/docker/volumes
PTEOF
  } > "$GS_PT_DIR/docker-compose.yml"
}

# gameserver-portainer enable [--secret]
gs_pt_enable() {
  local OTHER SECRET WANT_SECRET=0
  [ "${1:-}" = --secret ] && WANT_SECRET=1
  if ! command -v docker > /dev/null 2>&1
  then
    echo "Docker is not installed here. Portainer agent needs Docker."
    return 1
  fi
  OTHER=$(gs_pt_other_on_port)
  if [ -n "$OTHER" ] && ! docker ps --format '{{.Names}}' | grep -qx portainer-agent
  then
    echo "Port $GS_PT_PORT is already used by the container '$OTHER' (for example from the Proxmox helper)."
    echo "Nothing changed. Address in Portainer: $(gs_pt_ip):$GS_PT_PORT"
    mkdir -p "$GS_PT_DIR" && touch "$GS_PT_DIR/enabled"
    return 0
  fi
  mkdir -p "$GS_PT_DIR"
  NEW_SECRET=0
  if [ "$WANT_SECRET" = 1 ] && [ ! -f "$GS_PT_DIR/.env" ]
  then
    SECRET=$(tr -dc 'A-Za-z0-9' < /dev/urandom | head -c 32)
    (umask 077; printf 'AGENT_SECRET=%s\n' "$SECRET" > "$GS_PT_DIR/.env")
    NEW_SECRET=1
  fi
  gs_pt_write_compose
  if ! (cd "$GS_PT_DIR" && docker compose up -d)
  then
    echo "Could not start the Portainer agent. Game servers are untouched. Try: gameserver-portainer status"
    return 1
  fi
  touch "$GS_PT_DIR/enabled"
  echo
  echo "Portainer agent is running."
  echo "  In Portainer: Environments > Add environment > Docker Standalone > Agent"
  echo "  Environment address: $(gs_pt_ip):$GS_PT_PORT"
  if [ "$NEW_SECRET" = 1 ]
  then
    SECRET=$(. "$GS_PT_DIR/.env"; echo "$AGENT_SECRET")
    echo "  Agent secret (shown only now; saved in $GS_PT_DIR/.env). Set the same AGENT_SECRET"
    echo "  on the Portainer server, or the agent will refuse it:"
    echo "    $SECRET"
  elif [ -f "$GS_PT_DIR/.env" ]
  then
    echo "  This agent uses the secret in $GS_PT_DIR/.env (not shown again)."
  else
    echo "  No secret: the agent binds to the first Portainer server that connects."
    echo "  Add it right away and keep port 9001 to the home network only."
  fi
  echo
}

gs_pt_status() {
  local OTHER
  echo "Portainer agent address: $(gs_pt_ip):$GS_PT_PORT"
  if docker ps --format '{{.Names}}' 2>/dev/null | grep -qx portainer-agent
  then
    echo "  Status: running"
  else
    OTHER=$(gs_pt_other_on_port)
    if [ -n "$OTHER" ]
    then
      echo "  Status: port $GS_PT_PORT used by container '$OTHER'"
    else
      echo "  Status: not running (enable with: gameserver-portainer enable)"
    fi
  fi
}

gs_pt_disable() {
  if [ -f "$GS_PT_DIR/docker-compose.yml" ]
  then
    (cd "$GS_PT_DIR" && docker compose down) || return 1
  fi
  rm -f "$GS_PT_DIR/enabled"
  echo "Portainer agent stopped. Its secret, if any, is kept in $GS_PT_DIR/.env."
}

# gameserver-portainer [enable [--secret]|status|disable]
gs_portainer() {
  case "${1:-status}" in
    enable|on) gs_pt_enable "${2:-}" ;;
    status) gs_pt_status ;;
    disable|off) gs_pt_disable ;;
    -h | --help | help) echo "Usage: gameserver-portainer [enable|status|disable] [--secret]" ;;
    *) echo "Usage: gameserver-portainer [enable|status|disable] [--secret]"; return 1 ;;
  esac
}

# gameserver-check: hittar alias/funktioner som skuggar kommandona, gamla startrader och
# skal som skriver ut något när de inte är interaktiva.
gs_check() {
  local N T P OUT CNT F BAD=0
  # Testskalen ska inte skriva till .bash_history
  local HISTFILE=/dev/null
  export HISTFILE
  echo "=== Commands (as an interactive root shell sees them) ==="
  for N in $(gs_command_names)
  do
    T=$(GS_NO_BANNER=1 bash -ic "type -t '$N'" 2>/dev/null < /dev/null | tail -n1)
    P=$(type -P "$N" 2>/dev/null)
    if [ "$T" = file ] && [ "$P" = "/usr/local/bin/$N" ]
    then
      continue
    fi
    BAD=1
    case "$T" in
      alias) echo "  CONFLICT $N: is an alias: $(GS_NO_BANNER=1 bash -ic "alias '$N'" 2>/dev/null < /dev/null | tail -n1)" ;;
      function) echo "  CONFLICT $N: is a shell function (defined in a startup file), /usr/local/bin/$N is not used" ;;
      builtin|keyword) echo "  CONFLICT $N: is a bash $T" ;;
      file) echo "  CONFLICT $N: runs $P instead of /usr/local/bin/$N" ;;
      *) echo "  MISSING  $N: not found (re-run install-server-commands.sh or gameserver-update-lxc)" ;;
    esac
  done
  [ "$BAD" = 0 ] && echo "  OK: every command runs /usr/local/bin/<name>"

  echo
  echo "=== Old command names and other tools ==="
  CNT=0
  for N in $GS_OLD_COMMANDS
  do
    if [ -e "/usr/local/bin/$N" ] && grep -qE '^(\. /usr/local/lib/gameserver/common.sh|exec bash /usr/local/lib/gameserver/update-lxc.sh)' "/usr/local/bin/$N" 2>/dev/null
    then
      BAD=1; CNT=1
      echo "  OLD     /usr/local/bin/$N is a leftover from an older version (re-run gameserver-update-lxc)"
    fi
  done
  if [ -e /usr/local/bin/update ] && ! grep -qi 'community-scripts' /usr/local/bin/update 2>/dev/null
  then
    BAD=1; CNT=1
    echo "  SHADOW  /usr/local/bin/update hides the community-scripts helper's /usr/bin/update (re-run gameserver-update-lxc, or move it to a backup)"
  fi
  for F in /usr/bin/update /usr/local/bin/update /etc/profile.d/*.sh
  do
    if [ -f "$F" ] && grep -qi 'community-scripts' "$F" 2>/dev/null
    then
      CNT=1
      echo "  INFO    $F belongs to the Proxmox VE community-scripts helper (left exactly as it is)."
    fi
  done
  [ "$CNT" = 0 ] && echo "  OK: no old command names"

  echo
  echo "=== Startup files ==="
  for F in /etc/bash.bashrc /etc/profile /etc/profile.d/*.sh /root/.bashrc /root/.bash_aliases /root/.profile /root/.bash_profile
  do
    [ -f "$F" ] || continue
    if ! bash -n "$F" 2>/dev/null
    then
      BAD=1
      echo "  SYNTAX ERROR in $F: $(bash -n "$F" 2>&1 | head -n1)"
    fi
    OUT=$(grep -nE 'CUSTOM_CMDS|GAMESERVER_COMMANDS|enshrouded-help|alias help=' "$F" 2>/dev/null | grep -v 'removed by install-server-commands.sh')
    if [ -n "$OUT" ]
    then
      BAD=1
      echo "  OLD BANNER/ALIAS in $F:"
      echo "$OUT" | sed 's/^/    line /'
    fi
    for N in $(gs_command_names) help
    do
      if grep -nE "^[[:space:]]*(alias[[:space:]]+${N}=|(function[[:space:]]+)?${N}[[:space:]]*\(\))" "$F" > /dev/null 2>&1
      then
        BAD=1
        echo "  $F defines '$N':"
        grep -nE "^[[:space:]]*(alias[[:space:]]+${N}=|(function[[:space:]]+)?${N}[[:space:]]*\(\))" "$F" | sed 's/^/    line /'
      fi
    done
  done

  echo
  echo "=== Shell start ==="
  CNT=$(echo exit | bash -i 2>/dev/null | grep -c ' commands (')
  echo "  interactive shell (bash):      command list shown $CNT time(s) (expected 1)"
  [ "$CNT" = 1 ] || BAD=1
  CNT=$(echo exit | bash -il 2>/dev/null | grep -c ' commands (')
  echo "  interactive login (bash -l):   command list shown $CNT time(s) (expected 1)"
  [ "$CNT" = 1 ] || BAD=1
  # ssh 'command', scp and rsync start a non-login shell (bash -c): that one must be silent.
  OUT=$(bash -c true 2>&1)
  if [ -n "$OUT" ]
  then
    BAD=1
    echo "  NON-INTERACTIVE shells print output (breaks scp/rsync/ssh commands):"
    echo "$OUT" | head -n 5 | sed 's/^/    /'
  else
    echo "  non-interactive (bash -c): silent (expected)"
  fi
  # A login shell (bash -lc) may print the Proxmox helper's banner from /etc/profile.d. That does not
  # break ssh commands, scp or rsync, so it is information only.
  LOGOUT=$(bash -lc true 2>&1)
  if [ -n "$LOGOUT" ]
  then
    echo "  INFO    login shells (bash -lc) print the Proxmox helper's banner from /etc/profile.d (ssh, scp and rsync are not affected)"
  fi
  echo
  if [ "$BAD" = 0 ]
  then
    echo "gameserver-check: no problems found."
  else
    echo "gameserver-check: problems found (see above). Nothing was changed."
  fi
  return "$BAD"
}
