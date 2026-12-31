#!/bin/bash
# gameserver-update-lxc: settings that the new compose file reads from .env (SERVER_PUBLIC) are kept
# from the old compose file or the running container; when they cannot be read the update stops.
. "$REPO/tests/lib.sh"
export UPDATE_LXC_NO_MAIN=1
. "$REPO/lib/update-lxc.sh"
DOCKER_RUNNING=false
DOCKER_ENV=""
docker() {  # fake: only what ul_container_value asks for
  case "$*" in
    *State.Running*) echo "$DOCKER_RUNNING" ;;
    *Config.Env*) printf '%s\n' "$DOCKER_ENV" ;;
  esac
}
D=$(mktemp -d); DIR=$D; CONTAINER=valheim
NEW="$REPO/games/valheim/docker-compose.yml"
reset_env() { printf 'SERVER_NAME=x\nWORLD_NAME=y\n' > "$DIR/.env"; }
old() { printf 'services:\n  valheim:\n    environment:\n      - SERVER_NAME=${SERVER_NAME}\n      - WORLD_NAME=${WORLD_NAME}\n%s\n' "$1" > "$DIR/docker-compose.yml"; }

old "      - SERVER_PUBLIC=false"; reset_env; DOCKER_RUNNING=false
OUT=$(ul_env_carry "$DIR/docker-compose.yml" "$NEW" check); RC=$?
check "A: old literal false, not running: check passes" "0 0" "$RC $(grep -c SERVER_PUBLIC "$DIR/.env")"
ul_env_carry "$DIR/docker-compose.yml" "$NEW" apply > /dev/null
check "A: apply writes SERVER_PUBLIC=false to .env" "SERVER_PUBLIC=false" "$(grep SERVER_PUBLIC "$DIR/.env")"

old "      - SERVER_PUBLIC=false"; reset_env; DOCKER_RUNNING=false
old "      - X=1"; reset_env; DOCKER_RUNNING=false
OUT=$(ul_env_carry "$DIR/docker-compose.yml" "$NEW" check); RC=$?
check "B: nothing readable: stops, .env unchanged" "1 0" "$RC $(grep -c SERVER_PUBLIC "$DIR/.env")"
check "B: says so, names only" 1 "$(echo "$OUT" | grep -c 'STOP: cannot read SERVER_PUBLIC')"

old "      - X=1"; reset_env; DOCKER_RUNNING=true; DOCKER_ENV=$'PATH=/bin\nSERVER_PUBLIC=false'
OUT=$(ul_env_carry "$DIR/docker-compose.yml" "$NEW" apply); RC=$?
check "C: no literal, running container says false: value taken from it" "0 SERVER_PUBLIC=false" "$RC $(grep SERVER_PUBLIC "$DIR/.env")"

old "      - SERVER_PUBLIC=true"; reset_env; DOCKER_RUNNING=true; DOCKER_ENV="SERVER_PUBLIC=false"
OUT=$(ul_env_carry "$DIR/docker-compose.yml" "$NEW" check); RC=$?
check "D: compose and container disagree: stops" "1 0" "$RC $(grep -c SERVER_PUBLIC "$DIR/.env")"

printf 'SERVER_NAME=x\nWORLD_NAME=y\nSERVER_PUBLIC=false\n' > "$DIR/.env"; old "      - SERVER_PUBLIC=true"
OUT=$(ul_env_carry "$DIR/docker-compose.yml" "$NEW" check); RC=$?
check "E: already in .env: nothing to do" "0 " "$RC $OUT"

old "      - SERVER_PUBLIC=false
      - SERVER_PASS=secret123"; reset_env
OUT=$(ul_env_dropped "$DIR/docker-compose.yml" "$NEW")
check "F: dropped key is named, value never printed" "1 0" "$(echo "$OUT" | grep -c SERVER_PASS) $(echo "$OUT" | grep -c secret123)"
rm -rf "$D"
done_tests
