#!/bin/bash
# Fresh install with install.sh on a fake Proxmox host. The community-scripts Docker helper is replaced
# by tests/fake-pve/docker-helper.sh (it records what it gets and installs its own /usr/bin/update);
# the in-LXC part (install-server-commands.sh) really runs in the sandbox.
. "$REPO/tests/lib.sh"
install -m 755 "$REPO/tests/fake-docker" /usr/local/bin/docker
for f in pct pvesh; do install -m 755 "$REPO/tests/fake-pve/$f" "/usr/local/bin/$f"; done

check "install.sh runs the vanilla community-scripts Docker helper by default" 1 \
  "$(grep -c '^DOCKER_HELPER="${DOCKER_HELPER:-https://raw.githubusercontent.com/community-scripts/ProxmoxVE/main/ct/docker.sh}"$' "$REPO/install.sh")"
check "the helper is run as published (bash -c of the downloaded script)" 1 "$(grep -c 'bash -c "$(curl -fsSL "$DOCKER_HELPER")"' "$REPO/install.sh")"

OUT=$(printf '\n' | var_game=valheim var_servername="Friends" var_mcp=no \
  GS_RAW="file://$REPO" GS_API="file:///nonexistent" DOCKER_HELPER="file://$REPO/tests/fake-pve/docker-helper.sh" \
  bash "$REPO/install.sh" 2>&1)
check "install.sh exit code" 0 "$?"
echo "$OUT" | tail -n 2
check "helper got the game's settings" "var_cpu=4 var_ctid=105 var_disk=15 var_hostname=gameserver-valheim-friends var_os=debian var_ram=4096" \
  "$(grep -E '^var_(cpu|ctid|disk|hostname|os|ram)=' /var/log/fake-helper.env | tr '\n' ' ' | sed 's/ $//')"
md5sum /usr/bin/update > /tmp/helper-update.md5
check "passwords.env: 600 with a 16-character generated password" "600 1" "$(stat -c %a /opt/valheim/passwords.env) $(grep -cE '^SERVER_PASS=[A-Za-z0-9]{16}$' /opt/valheim/passwords.env)"
check ".env" "SERVER_NAME=gameserver-valheim-friends" "$(head -n1 /opt/valheim/.env)"
check "gameserver.conf written" 1 "$(grep -c '^GAME=valheim' /etc/gameserver.conf)"
check "deployed manifest recorded" 2 "$(wc -l < /var/lib/gameserver/deployed.sha256)"
check "server started (docker compose up)" 1 "$(grep 'compose up -d' /var/log/fake-docker.log | grep -vc 'cwd=/opt/portainer-agent')"
for N in gameserver-status gameserver-start gameserver-update gameserver-update-lxc gameserver-check gameserver-help gameserver-auto-update gameserver-password gameserver-passwords lxc-gameserver-help
do
  check "command $N" "/usr/local/bin/$N" "$(type -P "$N")"
done
for N in start stop status server-help update-lxc
do
  check "no short command $N" "" "$(type -P "$N")"
done
check "the helper's own update command is what 'update' runs" "/usr/bin/update community-scripts updater" "$(type -P update) $(update)"
check "list shown once in a new shell" 1 "$(echo exit | bash -i 2>/dev/null | banners)"
gameserver-check > /tmp/check.log 2>&1
check "gameserver-check passes, helper file only as INFO" "0 1" "$? $(grep -c 'INFO    /usr/bin/update belongs to the Proxmox VE community-scripts helper' /tmp/check.log)"
bash /opt/valheim/install-server-commands.sh valheim > /dev/null 2>&1
check "the helper's /usr/bin/update is unchanged after a re-install" 0 "$(md5sum --quiet -c /tmp/helper-update.md5 > /dev/null 2>&1; echo $?)"
[ "$FAILS" = 0 ] || cat /tmp/check.log

# MCP: installed in every LXC, and the installer shows how to connect an AI assistant
check "command gameserver-mcp" /usr/local/bin/gameserver-mcp "$(type -P gameserver-mcp)"
check "install output: Claude Code line" 1 "$(echo "$OUT" | grep -c 'claude mcp add gameserver-.* -- ssh -i .* -T root@.* gameserver-mcp serve')"
check "install output: JSON config for other clients" 1 "$(echo "$OUT" | grep -c '"mcpServers"')"
check "install output: how to update later" 1 "$(echo "$OUT" | grep -c "choose 'Update an existing one'")"
gameserver-mcp test > /tmp/mcp-test.log 2>&1
check "gameserver-mcp test passes" "0 1" "$? $(grep -c 'gameserver-mcp OK' /tmp/mcp-test.log)"
check "menu mentions gameserver-mcp" 2 "$(gameserver-help | grep -c 'gameserver-mcp')"

# ---- Running the installer again on a host with this LXC ----
echo "105        running                 gameserver-valheim-friends" > /run/fake-ct-list
snap() { (cd /opt/valheim && sha256sum passwords.env .env; stat -c '%n %a' passwords.env) ; sha256sum /etc/gameserver-autoupdate.conf; }
snap > /tmp/before.snap
cp -r "$BARE" /root/bare.git
printf 'REPO_URL=file:///root/bare.git\nREPO_BRANCH=main\nREPO_DIR=/opt/lxc-gameserver\nBACKUP_ROOT=/var/backups/gameserver\n' > /etc/gameserver-repo.conf
: > /var/log/fake-helper.env

OUT2=$(printf '\n' | var_action=new var_game=valheim var_servername="Friends" var_mcp=no \
  GS_RAW="file://$REPO" GS_API="file:///nonexistent" DOCKER_HELPER="file://$REPO/tests/fake-pve/docker-helper.sh" \
  bash "$REPO/install.sh" 2>&1)
check "same LXC name again: refused, helper never run" "1 1 0" "$? $(echo "$OUT2" | grep -c 'already exists (CT 105)') $(wc -l < /var/log/fake-helper.env)"

OUT3=$(printf '2\n105\ny\ny\n' | GS_RAW="file://$REPO" GS_API="file:///nonexistent" bash "$REPO/install.sh" 2>&1)
RC=$?
check "update via the installer: menu lists the LXC" 1 "$(echo "$OUT3" | grep -c 'CT 105 .*gameserver-valheim-friends')"
check "update via the installer: exit 0" 0 "$RC"
check "update via the installer: snapshot first" 1 "$(grep -c '^pct snapshot 105 gs-update-' /var/log/fake-pve.log)"
check "update via the installer: preview, then gameserver-update-lxc ran" "1 1" "$(echo "$OUT3" | grep -c 'Dry run: nothing was changed') $(echo "$OUT3" | grep -c 'is up to date. Game data, passwords and settings were kept')"
check "update via the installer: passwords, .env and settings unchanged" "" "$(snap | diff /tmp/before.snap -)"
check "update via the installer: temporary script removed" 0 "$(ls /tmp/gs-update-lxc-*.sh 2>/dev/null | wc -l)"
check "update via the installer: helper never run" 0 "$(wc -l < /var/log/fake-helper.env)"
[ "$RC" = 0 ] || echo "$OUT3" | tail -n 40

# Answering no to the preview changes nothing
OUT4=$(printf 'n\n' | var_update_ctid=105 var_snapshot=no GS_RAW="file://$REPO" bash "$REPO/install.sh" 2>&1)
check "update cancelled at the preview: exit 2, nothing changed" "2 1" "$? $(echo "$OUT4" | grep -c 'Cancelled. Nothing was changed.')"

# Storage without snapshots: asks before continuing, default no
touch /run/fake-no-snapshot
OUT5=$(printf '\n\n' | var_update_ctid=105 GS_RAW="file://$REPO" bash "$REPO/install.sh" 2>&1)
check "no snapshot possible: stops unless confirmed" "2 1" "$? $(echo "$OUT5" | grep -c 'cannot take snapshots')"
rm -f /run/fake-no-snapshot

# A hand-made LXC (no /etc/gameserver.conf) is never touched
mv /etc/gameserver.conf /tmp/gameserver.conf.keep
OUT6=$(var_update_ctid=105 GS_RAW="file://$REPO" bash "$REPO/install.sh" < /dev/null 2>&1)
check "LXC without gameserver.conf: exit 2, pointed to the migration guide" "2 1" "$? $(echo "$OUT6" | grep -c 'migrate-existing-lxc.md')"
mv /tmp/gameserver.conf.keep /etc/gameserver.conf
done_tests
