#!/bin/bash
# gameserver-mcp (code mode): the MCP server an AI assistant starts over SSH (runs in tests/sandbox.sh).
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

check "tools/list: exactly two tools (code mode)" "search_api run_code" \
  "$(rpc '{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{'"$META"'}}' | field '" ".join(t["name"] for t in r["result"]["tools"])')"
check "tool definitions stay small (under 2 KB)" 1 \
  "$(rpc '{"jsonrpc":"2.0","id":2,"method":"tools/list"}' | python3 -c 'import sys; print(int(len(sys.stdin.read()) < 2048))')"
check "search_api is read-only" True \
  "$(rpc '{"jsonrpc":"2.0","id":2,"method":"tools/list"}' | field 'str(r["result"]["tools"][0]["annotations"]["readOnlyHint"])')"

call() { rpc '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"'"$1"'","arguments":'"$2"'}}'; }
code() { call run_code "$(python3 -c 'import json,sys; print(json.dumps({"code": sys.argv[1]}))' "$1")"; }
text() { field 'r["result"]["content"][0]["text"]'; }

check "search_api: lists the whole API with signatures" 1 \
  "$(call search_api '{}' | text | grep -c '^gs.update_lxc(apply=False)')"
check "search_api: finds by word" "gs.server_log(lines=100)" "$(call search_api '{"query":"log"}' | text | grep -m1 '^gs.server_log')"
check "search_api: marks changing functions" 7 "$(call search_api '{}' | text | grep -c 'CHANGES')"
check "run_code: prints a value from the API" "True" "$(code 'print(gs.status() != "")' | field 'str(r["result"]["content"][0]["text"] == "True")')"
check "run_code: loops in one script" "3" "$(code 'n = 0
for i in range(3):
    n += 1
print(n)' | text)"
check "run_code: players() returns an int or None" "int-or-None" \
  "$(code 'p = gs.players()
print("int-or-None" if p is None or isinstance(p, int) else p)' | text)"
code 'gs.auto_update(False)' > /dev/null
check "run_code: auto_update(False) switches it off" 1 "$(grep -c '^AUTO_UPDATE=off' /etc/gameserver-autoupdate.conf)"
code 'gs.auto_update(True)' > /dev/null
check "run_code: auto_update(True) switches it on" 1 "$(grep -c '^AUTO_UPDATE=on' /etc/gameserver-autoupdate.conf)"
code 'gs.restart()' > /dev/null
check "run_code: restart runs docker compose down + up" 1 "$(grep 'compose up -d' /var/log/fake-docker.log | grep -vc 'cwd=/opt/portainer-agent')"

check "run_code: no imports (sandboxed)" "True" "$(code 'import os' | field 'str(r["result"]["isError"])')"
check "run_code: no open() or os access" "True" "$(code 'open("/etc/passwd")' | field 'str(r["result"]["isError"])')"
check "run_code: script error is a tool error" "True" "$(code 'x = 1/0' | field 'str(r["result"]["isError"])')"
check "run_code: after an error the server still works" "3" "$(code 'print(1+2)' | text)"
check "run_code: bad type is a tool error" "True" "$(call run_code '{"code":42}' | field 'str(r["result"]["isError"])')"
check "run_code: wrong argument type raises a clear error" 1 "$(code 'gs.server_log(lines=0)' | text | grep -c 'lines must be a whole number')"
check "run_code: passwords never appear" 0 "$(code 'print(gs.status()); print(gs.server_log()); print(gs.check())' | text | grep -c 'secret11\|secret22\|secret33')"
check "unknown tool: protocol error -32602" -32602 "$(call nope '{}' | field 'r["error"]["code"]')"
check "parse error answered, server keeps running" "-32700 2025-06-18" \
  "$(rpc 'not json' "$INIT" | field 'str(r["error"]["code"]) if "error" in r else r["result"]["protocolVersion"]' | tr '\n' ' ' | sed 's/ $//')"

# As started over SSH: a login shell must not print the command list into the JSON stream
check "bash -lc 'gameserver-mcp serve': only JSON on stdout" 1 "$(printf '%s\n' "$INIT" | bash -lc 'gameserver-mcp serve' 2>/dev/null | wc -l)"
check "gameserver-mcp setup: 3 steps + Claude Code line" "3 1" \
  "$(gameserver-mcp setup | grep -c '^STEP [123] -') $(gameserver-mcp setup | grep -c 'claude mcp add')"
gameserver-mcp test > /tmp/t.log 2>&1
check "gameserver-mcp test" "0 1" "$? $(grep -c 'gameserver-mcp OK' /tmp/t.log)"
check "generated.sha256 covers mcp-server.py" 1 "$(grep -c mcp-server.py /var/lib/gameserver/generated.sha256)"
done_tests
