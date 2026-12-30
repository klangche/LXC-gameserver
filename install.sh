#!/usr/bin/env bash
# LXC-gameserver installer. Run on the Proxmox host shell (same line for every game):
#   bash -c "$(curl -fsSL https://raw.githubusercontent.com/klangche/LXC-gameserver/main/install.sh)"
# Asks only for the game (everything else is automatic), runs the community-scripts Docker helper with the game's settings,
# then installs the game server, passwords and the gameserver-* commands inside the LXC.
# The helper is run exactly as community-scripts publishes it; nothing it installs is changed.
# Run it again on a host that already has game LXCs to update one of them instead: its data,
# passwords and settings are kept (snapshot first, then gameserver-update-lxc with backup + rollback).
# Optional: var_action (new/update), var_update_ctid, var_snapshot (yes/no), var_mcp (yes/no, default no), var_autoupdate (yes/no; if unset, the installer asks, default yes), var_game, var_cpu, var_ram, var_disk, var_os, var_ctid, var_servername, var_version, GS_RAW
set -euo pipefail

GS_RAW="${GS_RAW:-https://raw.githubusercontent.com/klangche/LXC-gameserver/main}"
GS_API="${GS_API:-https://api.github.com/repos/klangche/LXC-gameserver/contents/games}"
DOCKER_HELPER="${DOCKER_HELPER:-https://raw.githubusercontent.com/community-scripts/ProxmoxVE/main/ct/docker.sh}"

die() { echo "ERROR: $*" >&2; exit 1; }
command -v pct > /dev/null 2>&1 || die "Run this on a Proxmox VE host."
[ "$(id -u)" -eq 0 ] || die "Run as root."

yes_no() {  # yes_no QUESTION DEFAULT(y/n) [PRESET]
  local A="${3:-}"
  [ -n "$A" ] || read -r -p "$1 [$([ "$2" = y ] && echo Y/n || echo y/N)]: " A
  A="${A:-$2}"
  case "$A" in y | Y | yes | YES | 1 | true) return 0 ;; *) return 1 ;; esac
}

# ---- 0. New server, or update an existing one ----
# Existing game LXCs (name gameserver-<game>-<servername>): "VMID|status|name"
EXISTING=()
while read -r id st rest
do
  name="${rest##* }"
  [[ "$id" =~ ^[0-9]+$ ]] && [[ "$name" == gameserver-* ]] && EXISTING+=("$id|$st|$name")
done < <(pct list 2> /dev/null || true)

ACTION="${var_action:-}"
[ -n "${var_update_ctid:-}" ] && ACTION="${ACTION:-update}"
if [ -z "$ACTION" ] && [ "${#EXISTING[@]}" -gt 0 ]
then
  echo "=== Game server LXCs on this host ==="
  for e in "${EXISTING[@]}"
  do
    IFS='|' read -r id st name <<< "$e"
    printf '  CT %-6s %-9s %s\n' "$id" "$st" "$name"
  done
  echo "  1) Install a new game server"
  echo "  2) Update an existing one (game data, passwords and settings are kept)"
  read -r -p "Choose [1]: " ACTION
fi
case "${ACTION:-new}" in 2 | update | u) ACTION=update ;; *) ACTION=new ;; esac

# Updates one existing LXC to the newest version of the commands. Never touches game data,
# passwords.env, .env or settings: gameserver-update-lxc backs everything up, verifies and rolls back.
update_existing() {
  local CT="${var_update_ctid:-}" STAMP TMP RC
  if [ -z "$CT" ]
  then
    read -r -p "CT ID to update: " CT
  fi
  [[ "$CT" =~ ^[0-9]+$ ]] || die "Invalid CT ID '$CT'."
  pct status "$CT" 2> /dev/null | grep -q running || die "CT $CT is not running. Start it first: pct start $CT"
  if ! pct exec "$CT" -- test -f /etc/gameserver.conf
  then
    echo "CT $CT has no /etc/gameserver.conf: it was set up by hand or by a very old version."
    echo "Nothing was changed. Migrate it step by step with:"
    echo "  https://github.com/klangche/LXC-gameserver/blob/main/docs/migrate-existing-lxc.md"
    exit 2
  fi

  # Extra safety net: a Proxmox snapshot of the whole LXC (if its storage supports snapshots)
  STAMP="$(date +%Y%m%d%H%M%S)"
  if yes_no "Take a Proxmox snapshot of CT $CT first (instant way back)?" y "${var_snapshot:-}"
  then
    if pct snapshot "$CT" "gs-update-$STAMP" --description "before LXC-gameserver update" > /dev/null 2>&1
    then
      echo "  snapshot gs-update-$STAMP created (undo everything: pct rollback $CT gs-update-$STAMP)"
    else
      echo "  This storage cannot take snapshots. A full backup is: vzdump $CT --mode snapshot --compress zstd"
      echo "  (gameserver-update-lxc still makes its own verified backup of data and configuration.)"
      yes_no "Continue without a snapshot?" n "${var_snapshot_continue:-}" || { echo "Cancelled. Nothing was changed."; exit 2; }
    fi
  fi

  # Tools gameserver-update-lxc needs (older installs may not have git)
  pct exec "$CT" -- bash -c "command -v git > /dev/null && command -v flock > /dev/null || { apt-get update -qq && apt-get install -y -qq git util-linux; }" > /dev/null || true

  # Always the newest gameserver-update-lxc, so that older versions (even those without it) update the same way
  TMP="/tmp/gs-update-lxc-$STAMP.sh"
  curl -fsSL "$GS_RAW/lib/update-lxc.sh" | pct exec "$CT" -- tee "$TMP" > /dev/null || die "Could not download update-lxc.sh."
  echo
  echo "=== Preview (nothing is changed) ==="
  set +e
  pct exec "$CT" -- bash "$TMP" --dry-run
  RC=$?
  if [ "$RC" = 0 ] && yes_no "Apply this update to CT $CT?" n "${var_update_yes:-}"
  then
    pct exec "$CT" -- bash "$TMP" --yes
    RC=$?
  elif [ "$RC" = 0 ]
  then
    RC=2
    echo "Cancelled. Nothing was changed."
  fi
  set -e
  pct exec "$CT" -- rm -f "$TMP" || true
  case "$RC" in
    0) echo; echo "CT $CT is up to date. Game data, passwords and settings were kept." ;;
    2) echo; echo "Stopped before any change (see above). Nothing was changed." ;;
    3) echo; echo "The update failed and was rolled back automatically (see above)." ;;
    *) echo; echo "The update reported a problem (exit $RC). Check the output above; backups are in /var/backups/gameserver in the LXC." ;;
  esac
  [ "$RC" = 0 ] && pct exec "$CT" -- gameserver-mcp setup 2> /dev/null || true
  exit "$RC"
}
[ "$ACTION" = update ] && update_existing

# ---- 1. Game ----
GAMES=()
while IFS= read -r g
do
  [ -n "$g" ] && GAMES+=("$g")
done < <(curl -fsSL "$GS_API" 2> /dev/null | grep -oE '"name": *"[a-z0-9_-]+"' | sed -E 's/.*"([^"]+)"$/\1/' | sort)
[ "${#GAMES[@]}" -gt 0 ] || GAMES=(cs2 enshrouded minecraft rust valheim windrose)

CHOICE="${var_game:-}"
if [ -z "$CHOICE" ]
then
  echo "=== Available games ==="
  i=1
  for g in "${GAMES[@]}"
  do
    printf '  %2d) %s\n' "$i" "$g"; i=$((i + 1))
  done
  echo "Type a number, or start typing a name to filter the list."
  FILTER=""
  while [ -z "$CHOICE" ]
  do
    read -r -p "Game${FILTER:+ (filter: $FILTER)}: " IN
    if [[ "$IN" =~ ^[0-9]+$ ]] && [ "$IN" -ge 1 ] && [ "$IN" -le "${#GAMES[@]}" ]
    then
      CHOICE="${GAMES[$((IN - 1))]}"; break
    fi
    IN="$(echo "$IN" | tr '[:upper:]' '[:lower:]')"
    MATCHES=()
    for g in "${GAMES[@]}"
    do
      [ "$g" = "$IN" ] && { MATCHES=("$g"); break; }
      [[ "$g" == *"$IN"* ]] && MATCHES+=("$g")
    done
    if [ "${#MATCHES[@]}" -eq 1 ]
    then
      CHOICE="${MATCHES[0]}"
    elif [ "${#MATCHES[@]}" -eq 0 ]
    then
      echo "  No game matches '$IN'."; FILTER=""
    else
      echo "  Matches: ${MATCHES[*]}"; FILTER="$IN"
    fi
  done
fi
[[ "$CHOICE" =~ ^[a-z0-9_-]+$ ]] || die "Invalid game '$CHOICE'."

CONF="$(curl -fsSL "$GS_RAW/games/$CHOICE/game.conf")" || die "No game.conf for '$CHOICE'."
eval "$CONF"
echo "=== $TITLE gameserver ==="

# ---- 2. Servername: no prompt. A random name unless var_servername is set ----
slug() { echo "$1" | tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-z0-9]+/-/g; s/^-+|-+$//g'; }
lxc_name_for() { local h="gameserver-$GAME-$1"; echo "${h:0:63}"; }
ct_of_name() {
  local e
  for e in "${EXISTING[@]}"
  do
    [ "${e##*|}" = "$1" ] && { echo "${e%%|*}"; return 0; }
  done
  return 1
}
name_taken() { ct_of_name "$1" > /dev/null; }
SERVERNAME="${var_servername:-}"
if [ -n "$SERVERNAME" ] && [ -z "$(slug "$SERVERNAME")" ]
then
  die "var_servername must contain letters or numbers (got '$SERVERNAME')."
fi
if [ -z "$SERVERNAME" ]
then
  mapfile -t SERVER_NAMES < <(curl -fsSL "$GS_RAW/server-names.txt" | grep -vE '^[[:space:]]*(#|$)')
  [ "${#SERVER_NAMES[@]}" -gt 0 ] || die "No random server names found in $GS_RAW/server-names.txt."
  for _ in $(seq 1 50)
  do
    SERVERNAME="${SERVER_NAMES[$((RANDOM % ${#SERVER_NAMES[@]}))]}"
    name_taken "$(lxc_name_for "$(slug "$SERVERNAME")")" || break
  done
  echo "Random servername: $SERVERNAME (set var_servername=... to choose your own)"
fi
SLUG="$(slug "$SERVERNAME")"
HOSTNAME_CT="$(lxc_name_for "$SLUG")"
if name_taken "$HOSTNAME_CT"
then
  die "An LXC named $HOSTNAME_CT already exists (CT $(ct_of_name "$HOSTNAME_CT")); it is left alone. Run again with var_servername=<other name>, or choose 'Update an existing one'."
fi
echo "LXC name: $HOSTNAME_CT"

# ---- 2b. Auto-update: on by default (Enter). Only asked when var_autoupdate is not set ----
AUTOUPDATE="${var_autoupdate:-}"
if [ -z "$AUTOUPDATE" ]
then
  read -r -p "Auto-update (update the game when no one is playing)? [Y/n]: " A || true
  case "${A:-}" in n | N | no | NO | off | OFF) AUTOUPDATE=no ;; *) AUTOUPDATE=yes ;; esac
fi
case "$AUTOUPDATE" in n | N | no | NO | 0 | false | off) AUTOUPDATE=no ;; *) AUTOUPDATE=yes ;; esac

# ---- 3. Passwords: generated, no prompt. Shown at the end; change with gameserver-password ----
declare -A PW
gen_pw() { local p; p="$(LC_ALL=C tr -dc 'A-Za-z0-9' < /dev/urandom 2> /dev/null | head -c 16)" || true; echo "$p"; }
for entry in "${PASSWORDS[@]}"
do
  key="${entry%%|*}"
  PW[$key]="$(gen_pw)"
done

# ---- 3b. Optional filesystem MCP container: off unless var_mcp=yes (no prompt) ----
MCP="${var_mcp:-no}"
case "$MCP" in y | Y | yes | YES | 1 | true) MCP=yes ;; *) MCP=no ;; esac

# ---- 4. Create the LXC with the community-scripts Docker helper ----
export var_cpu="${var_cpu:-$GAME_CPU}" var_ram="${var_ram:-$GAME_RAM}" var_disk="${var_disk:-$GAME_DISK}"
export var_os="${var_os:-debian}"
export var_hostname="$HOSTNAME_CT"
export var_ctid="${var_ctid:-$(pvesh get /cluster/nextid)}"
echo "Running community-scripts Docker helper (CPU $var_cpu, RAM $var_ram MB, disk ${var_disk}G, suggested CT $var_ctid)..."
# The helper's menu lets the user change the CT ID and hostname, so the new LXC is found by
# what changed: the only ID that appeared while the helper ran. Never an existing LXC.
IDS_BEFORE="$(pct list 2> /dev/null | awk 'NR>1 {print $1}' | sort || true)"
bash -c "$(curl -fsSL "$DOCKER_HELPER")"
IDS_NEW="$(comm -13 <(printf '%s\n' "$IDS_BEFORE") <(pct list 2> /dev/null | awk 'NR>1 {print $1}' | sort || true) | grep -v '^$' || true)"
[ "$(printf '%s\n' "$IDS_NEW" | grep -c .)" -eq 1 ] \
  || die "Could not find exactly one new LXC after the Docker helper (new IDs: '${IDS_NEW:-none}'). Nothing was installed into an existing LXC. Check 'pct list'."
CTID="$IDS_NEW"
HOSTNAME_CT="$(pct config "$CTID" 2> /dev/null | awk '/^hostname:/ {print $2}')"
[ -n "$HOSTNAME_CT" ] || HOSTNAME_CT="gameserver-$GAME-$SLUG"
echo "New LXC: CT $CTID ($HOSTNAME_CT)"
pct status "$CTID" 2> /dev/null | grep -q running || die "LXC $CTID is not running; the Docker helper did not finish."

# ---- 5. Install the game server, passwords and commands ----
pct exec "$CTID" -- bash -c "command -v docker > /dev/null && command -v nano > /dev/null || { apt-get update -qq && apt-get install -y -qq curl ca-certificates nano; }; command -v docker > /dev/null || { curl -fsSL https://get.docker.com | sh && systemctl enable --now docker; }"

DIR="/opt/$GAME"
pct exec "$CTID" -- mkdir -p "$DIR"
for f in "${FILES[@]}"
do
  curl -fsSL "$GS_RAW/games/$GAME/$f" | pct exec "$CTID" -- tee "$DIR/$f" > /dev/null
done

{
  echo "# Passwords for $TITLE. Edit with gameserver-password, then run gameserver-restart."
  for entry in "${PASSWORDS[@]}"
  do
    key="${entry%%|*}"
    echo "# ${entry#*|}"
    echo "$key=${PW[$key]}"
  done
} | pct exec "$CTID" -- tee "$DIR/passwords.env" > /dev/null
pct exec "$CTID" -- chmod 600 "$DIR/passwords.env"

WORLD="${SLUG:-$GAME}"
printf 'SERVER_NAME=%s\nWORLD_NAME=%s\n' "$HOSTNAME_CT" "$WORLD" | pct exec "$CTID" -- tee "$DIR/.env" > /dev/null

pct exec "$CTID" -- bash "$DIR/install-server-commands.sh" "$GAME" --record-deployed
if [ "$AUTOUPDATE" = no ]
then
  pct exec "$CTID" -- gameserver-auto-update off > /dev/null
fi
pct exec "$CTID" -- bash -c ". /usr/local/lib/gameserver/common.sh && gs_start"

if [ "$MCP" = "yes" ]
then
  pct exec "$CTID" -- mkdir -p /opt/mcp
  # Nya installationer: containern får spelets namn (t.ex. valheim-mcp), så den syns i Portainer
  curl -fsSL "$GS_RAW/mcp/docker-compose.yml" | sed "s/container_name: mcp$/container_name: ${GAME}-mcp/" | pct exec "$CTID" -- tee /opt/mcp/docker-compose.yml > /dev/null
  pct exec "$CTID" -- docker compose -f /opt/mcp/docker-compose.yml up -d
fi

IP="$(pct exec "$CTID" -- hostname -I 2> /dev/null | awk '{print $1}')"
echo
echo "Done. $TITLE server '$HOSTNAME_CT' (CT $CTID) is starting at ${IP:-unknown}."
echo
echo "Game passwords (saved in $DIR/passwords.env in the LXC; change them with gameserver-password, then gameserver-restart):"
for entry in "${PASSWORDS[@]}"
do
  key="${entry%%|*}"
  echo "  ${entry#*|}: ${PW[$key]}"
done
echo "Enter it with: pct enter $CTID   (commands: gameserver-help, gameserver-password, gameserver-status, ...)"
# How to connect an AI assistant (gameserver-mcp is installed in every LXC; also: gameserver-mcp in the LXC)
pct exec "$CTID" -- gameserver-mcp setup 2> /dev/null || true
[ "$MCP" = "yes" ] && echo "Filesystem MCP container (streamable HTTP, files in /opt) at http://${IP:-unknown}:8000/mcp - LAN only, no authentication."
echo "Update this server later: run this installer again and choose 'Update an existing one', or gameserver-update-lxc in the LXC."
