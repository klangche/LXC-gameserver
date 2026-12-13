#!/bin/bash
# gameserver-mcp: the MCP server an AI assistant starts over SSH (runs in tests/sandbox.sh).
. "$REPO/tests/lib.sh"
install -m 755 "$REPO/tests/fake-docker" /usr/local/bin/docker
mkdir -p /opt/enshrouded/game/savegame
cp "$REPO/games/enshrouded/docker-compose.yml" /opt/enshrouded/docker-compose.yml
printf 'SERVER_ROLE_0_PASSWORD=secret11\nSERVER_ROLE_1_PASSWORD=secret22\nSERVER_ROLE_2_PASSWORD=secret33\n' > /opt/enshrouded/passwords.env
bash "$REPO/games/enshrouded/install-server-commands.sh" enshrouded > /dev/null 2>&1
check "installed" /usr/local/bin/gameserver-mcp "$(type -P gameserver-mcp)"

# rpc 'json lines...': runs the server like an SSH client would (no terminal)
rpc() { printf '%s\n' "$@" | gameserver-mcp 2>/dev/null; }
field() { python3 -c 'import json,sys
for l in sys.stdin:
    r=json.loads(l)
    print(eval(sys.argv[1]))' "$1"; }

INIT='{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"t","version":"1"}}}'
check "legacy initialize: negotiates the client's version" "2025-06-18 lxc-gameserver" \
  "$(rpc "$INIT" | field 'r["result"]["protocolVersion"]+" "+r["result"]["serverInfo"]["name"]')"
check "unknown legacy version: answers with the newest handshake version" 2025-11-25 \
  "$(rpc '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"1999-01-01","capabilities":{}}}' | field 'r["result"]["protocolVersion"]')"
check "notifications get no answer" "" "$(rpc '{"jsonrpc":"2.0","method":"notifications/initialized"}')"

META='"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}}'
check "2026-07-28: server/discover" "2026-07-28 complete private" \
  "$(rpc '{"jsonrpc":"2.0","id":1,"method":"server/discover","params":{'"$META"'}}' | field 'r["result"]["supportedVersions"][0]+" "+r["result"]["resultType"]+" "+r["result"]["cacheScope"]')"
check "2026-07-28: unsupported version -> -32022" "-32022 1999-01-01" \
  "$(rpc '{"jsonrpc":"2.0","id":1,"method":"tools/list","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"1999-01-01"}}}' | field 'str(r["error"]["code"])+" "+r["error"]["data"]["requested"]')"

TOOLS=$(rpc '{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{'"$META"'}}' | field '" ".join(t["name"] for t in r["result"]["tools"])')
check "tools/list" "status players server_log versions auto_update_status check start stop restart backup update auto_update_set update_lxc" "$TOOLS"
check "read-only tools are marked read-only" "status players server_log versions auto_update_status check" \
  "$(rpc '{"jsonrpc":"2.0","id":2,"method":"tools/list"}' | field '" ".join(t["name"] for t in r["result"]["tools"] if t["annotations"]["readOnlyHint"])')"

call() { rpc '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"'"$1"'","arguments":'"${2:-{\}}"'}}'; }
check "status: runs gameserver-status" "False 1" "$(call status | field 'str(r["result"]["isError"])+" "+str(int("Container status" in r["result"]["content"][0]["text"]))')"
: > /var/log/fake-docker.log
check "server_log: last N lines, not followed" "False" "$(call server_log '{"lines":5}' | field 'str(r["result"]["isError"])')"
check "server_log: docker compose logs --tail 5 without -f" 1 "$(grep -c 'compose logs --no-color --tail 5$' /var/log/fake-docker.log)"
check "server_log: bad argument is a tool error" "True" "$(call server_log '{"lines":0}' | field 'str(r["result"]["isError"])')"
check "unknown tool: protocol error -32602" -32602 "$(call nope | field 'r["error"]["code"]')"
check "players: answers even without a reachable server" 1 "$(call players | field 'r["result"]["content"][0]["text"]' | grep -cE 'player\(s\) online|unknown')"
call auto_update_set '{"enabled":false}' > /dev/null
check "auto_update_set false: switched off" 1 "$(grep -c '^AUTO_UPDATE=off' /etc/gameserver-autoupdate.conf)"
call auto_update_set '{"enabled":true}' > /dev/null
check "auto_update_set true: switched on" 1 "$(grep -c '^AUTO_UPDATE=on' /etc/gameserver-autoupdate.conf)"
check "restart: runs docker compose down + up" "False" "$(call restart | field 'str(r["result"]["isError"])')"
check "passwords never appear in any answer" 0 "$(for t in status server_log auto_update_status check; do call "$t"; done | grep -c 'secret11\|secret22\|secret33')"
check "parse error answered, server keeps running" "-32700 2025-06-18" \
  "$(rpc 'not json' "$INIT" | field 'str(r["error"]["code"]) if "error" in r else r["result"]["protocolVersion"]' | tr '\n' ' ' | sed 's/ $//')"

# As started over SSH: a login shell must not print the command list into the JSON stream
check "bash -lc 'gameserver-mcp serve': only JSON on stdout" 1 "$(printf '%s\n' "$INIT" | bash -lc 'gameserver-mcp serve' 2>/dev/null | wc -l)"
check "gameserver-mcp setup: Claude Code + JSON instructions" "1 1" \
  "$(gameserver-mcp setup | grep -c 'claude mcp add') $(gameserver-mcp setup | grep -c '"command": "ssh"')"
gameserver-mcp test > /tmp/t.log 2>&1
check "gameserver-mcp test" "0 1" "$? $(grep -c '13 tools' /tmp/t.log)"
check "generated.sha256 covers mcp-server.py" 1 "$(grep -c mcp-server.py /var/lib/gameserver/generated.sha256)"
done_tests
