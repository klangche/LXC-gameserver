#!/usr/bin/env python3
"""gameserver-mcp: MCP server (stdio) that lets an AI assistant manage this game server.

Started by the command "gameserver-mcp serve" (or "gameserver-mcp" with no terminal), normally
over SSH from the AI client:  ssh -T root@<lxc-ip> gameserver-mcp serve
Every tool runs one of the gameserver-* commands, so it behaves exactly like typing it.
Passwords are never read or returned. Standard library only (python3 is already installed).

Speaks both MCP protocol styles: the stateless 2026-07-28 revision (server/discover, version in
_meta of every request) and the older initialize handshake (2024-11-05 .. 2025-11-25).
"""
import json
import os
import re
import subprocess
import sys

SERVER_NAME = "lxc-gameserver"
SERVER_VERSION = "1.0.0"
SUPPORTED = ["2026-07-28", "2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
STATELESS = "2026-07-28"
LIB = "/usr/local/lib/gameserver"
BIN = "/usr/local/bin"
CONF = "/etc/gameserver.conf"
MAX_OUTPUT = 30000
ANSI = re.compile(r"\x1b\[[0-9;?]*[A-Za-z]|\r")


def read_conf():
    conf = {}
    try:
        with open(CONF) as f:
            for line in f:
                m = re.match(r"^([A-Z_][A-Z0-9_]*)=(.*)$", line.strip())
                if m:
                    conf[m.group(1)] = m.group(2).strip("\"'")
    except OSError:
        pass
    return conf


GAME = read_conf().get("GAME", "game")

INSTRUCTIONS = (
    "Manages the %s game server in this LXC container. Every tool runs one of the server's "
    "gameserver-* commands and returns its output. Read-only tools (status, players, server_log, "
    "versions, auto_update_status, check) are always safe. start/stop/restart/update interrupt "
    "players: check 'players' first and tell the user. 'update' makes a savegame backup before it "
    "updates the game. Passwords are not available through this server." % GAME
)


def run(argv, timeout):
    env = dict(os.environ, GS_NO_BANNER="1", TERM="dumb", NO_COLOR="1",
               PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin")
    try:
        p = subprocess.run(argv, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                           stderr=subprocess.STDOUT, timeout=timeout, env=env)
        out, code = p.stdout.decode("utf-8", "replace"), p.returncode
    except subprocess.TimeoutExpired as e:
        out = (e.stdout or b"").decode("utf-8", "replace")
        out += "\n[stopped after %d seconds]" % timeout
        code = 124
    except OSError as e:
        out, code = "cannot run %s: %s" % (argv[0], e), 127
    out = ANSI.sub("", out).strip()
    if len(out) > MAX_OUTPUT:
        out = "[... %d characters cut ...]\n" % (len(out) - MAX_OUTPUT) + out[-MAX_OUTPUT:]
    return code, out


def cmd(name, *args, timeout=120):
    return run([os.path.join(BIN, name)] + list(args), timeout)


def lib(func, *args, timeout=60):
    script = ". %s/common.sh && %s \"$@\"" % (LIB, func)
    return run(["bash", "-c", script, "gameserver-mcp"] + [str(a) for a in args], timeout)


def t_players(_):
    code, out = lib("gs_au_players", timeout=20)
    if code == 0 and out.strip().isdigit():
        return 0, "%s player(s) online" % out.strip()
    return 0, "unknown (the server is not answering the player query, or this game has none)"


def t_server_log(a):
    lines = a.get("lines", 100)
    if not isinstance(lines, int) or isinstance(lines, bool) or not 1 <= lines <= 1000:
        raise ValueError("lines must be a whole number from 1 to 1000")
    return lib("gs_logtail", lines, timeout=60)


def t_auto_update_set(a):
    enabled = a.get("enabled")
    if not isinstance(enabled, bool):
        raise ValueError("enabled must be true or false")
    return cmd("gameserver-auto-update", "on" if enabled else "off")


def t_update_lxc(a):
    dry_run = a.get("dry_run", True)
    if not isinstance(dry_run, bool):
        raise ValueError("dry_run must be true or false")
    if dry_run:
        return cmd("gameserver-update-lxc", "--dry-run", timeout=600)
    return cmd("gameserver-update-lxc", "--yes", timeout=3600)


NO_ARGS = {"type": "object", "properties": {}, "additionalProperties": False}
RO = {"readOnlyHint": True, "destructiveHint": False, "idempotentHint": True, "openWorldHint": False}
CHANGE = {"readOnlyHint": False, "destructiveHint": False, "idempotentHint": True, "openWorldHint": False}

# name, title, description, input schema, annotations, handler (deterministic order)
TOOLS = [
    ("status", "Server status",
     "Container/service status and the last lines of the server log (gameserver-status).",
     NO_ARGS, RO, lambda a: cmd("gameserver-status")),
    ("players", "Players online",
     "Number of players online right now (Steam query or Minecraft RCON). Check this before "
     "stopping, restarting or updating.",
     NO_ARGS, RO, t_players),
    ("server_log", "Server log",
     "The last lines of the game server log (not live).",
     {"type": "object", "properties": {"lines": {"type": "integer", "minimum": 1, "maximum": 1000,
                                                 "default": 100, "description": "How many lines"}},
      "additionalProperties": False},
     RO, t_server_log),
    ("versions", "Game versions",
     "Installed vs latest game version (gameserver-versions). Contacts Docker Hub/Steam.",
     NO_ARGS, dict(RO, openWorldHint=True), lambda a: cmd("gameserver-versions", timeout=300)),
    ("auto_update_status", "Auto-update settings",
     "Automatic game update settings and the last lines of its log.",
     NO_ARGS, RO,
     lambda a: (lambda s, l: (s[0], s[1] + "\n\n=== Last auto-update log lines ===\n" + l[1]))(
         cmd("gameserver-auto-update", "status"), cmd("gameserver-auto-update", "log"))),
    ("check", "Health check",
     "Checks the gameserver-* commands and shell startup files for problems (gameserver-check). "
     "Changes nothing.",
     NO_ARGS, RO, lambda a: cmd("gameserver-check")),
    ("start", "Start server", "Start the game server (gameserver-start).",
     NO_ARGS, CHANGE, lambda a: cmd("gameserver-start", timeout=600)),
    ("stop", "Stop server",
     "Stop the game server (gameserver-stop). Players are disconnected.",
     NO_ARGS, dict(CHANGE, destructiveHint=True), lambda a: cmd("gameserver-stop", timeout=600)),
    ("restart", "Restart server",
     "Restart the game server (gameserver-restart). Players are disconnected.",
     NO_ARGS, dict(CHANGE, destructiveHint=True), lambda a: cmd("gameserver-restart", timeout=600)),
    ("backup", "Backup savegame",
     "Make a savegame backup in the game folder's backups/ (gameserver-backup).",
     NO_ARGS, dict(CHANGE, idempotentHint=False), lambda a: cmd("gameserver-backup", timeout=1800)),
    ("update", "Update game",
     "Back up the savegame, update the game (image/server files) and restart (gameserver-update). "
     "Players are disconnected. Can take many minutes.",
     NO_ARGS, dict(CHANGE, destructiveHint=True, openWorldHint=True),
     lambda a: cmd("gameserver-update", timeout=3600)),
    ("auto_update_set", "Turn auto-update on/off",
     "Switch automatic game updates on or off (gameserver-auto-update on|off).",
     {"type": "object", "properties": {"enabled": {"type": "boolean"}}, "required": ["enabled"],
      "additionalProperties": False},
     CHANGE, t_auto_update_set),
    ("update_lxc", "Update the server commands",
     "Update this LXC's gameserver-* commands and compose file from the Git repository "
     "(gameserver-update-lxc). Game data, passwords and settings are kept; it backs up first and "
     "rolls back on failure. dry_run=true (default) only shows what would change. Exit code 2 "
     "means it stopped for a decision and nothing was changed.",
     {"type": "object", "properties": {"dry_run": {"type": "boolean", "default": True}},
      "additionalProperties": False},
     dict(CHANGE, idempotentHint=False, openWorldHint=True), t_update_lxc),
]
BY_NAME = {t[0]: t for t in TOOLS}


def tool_list():
    return [{"name": n, "title": ti, "description": d, "inputSchema": s,
             "annotations": dict(an, title=ti)} for n, ti, d, s, an, _ in TOOLS]


def call_tool(params):
    name = params.get("name")
    args = params.get("arguments") or {}
    if name not in BY_NAME:
        raise LookupError("unknown tool: %s" % name)
    if not isinstance(args, dict):
        raise ValueError("arguments must be an object")
    try:
        code, out = BY_NAME[name][5](args)
    except ValueError as e:
        return {"content": [{"type": "text", "text": str(e)}], "isError": True}
    text = out or "(no output)"
    if code != 0:
        text += "\n[exit code %d]" % code
    return {"content": [{"type": "text", "text": text}],
            "structuredContent": {"exitCode": code, "output": out},
            "isError": code != 0}


class RpcError(Exception):
    def __init__(self, code, message, data=None):
        Exception.__init__(self, message)
        self.code, self.message, self.data = code, message, data


CAPABILITIES = {"tools": {"listChanged": False}}
SERVER_INFO = {"name": SERVER_NAME, "title": "LXC game server (%s)" % GAME, "version": SERVER_VERSION}


def handle(method, params):
    meta = params.get("_meta") or {}
    requested = meta.get("io.modelcontextprotocol/protocolVersion")
    if requested is not None and requested not in SUPPORTED:
        raise RpcError(-32022, "Unsupported protocol version",
                       {"supported": SUPPORTED, "requested": requested})
    if method == "initialize":
        want = params.get("protocolVersion")
        legacy = [v for v in SUPPORTED if v != STATELESS]
        return {"protocolVersion": want if want in legacy else legacy[0],
                "capabilities": CAPABILITIES, "serverInfo": SERVER_INFO,
                "instructions": INSTRUCTIONS}
    if method == "server/discover":
        return {"supportedVersions": SUPPORTED, "capabilities": CAPABILITIES,
                "instructions": INSTRUCTIONS, "ttlMs": 3600000, "cacheScope": "private"}
    if method == "ping":
        return {}
    if method == "tools/list":
        return {"tools": tool_list(), "ttlMs": 3600000, "cacheScope": "private"}
    if method == "tools/call":
        try:
            return call_tool(params)
        except LookupError as e:
            raise RpcError(-32602, str(e))
    if method in ("resources/list", "prompts/list"):
        return {method.split("/")[0]: [], "ttlMs": 3600000, "cacheScope": "private"}
    raise RpcError(-32601, "Method not found: %s" % method)


def respond(msg):
    sys.stdout.write(json.dumps(msg, separators=(",", ":")) + "\n")
    sys.stdout.flush()


def process(msg):
    if not isinstance(msg, dict) or msg.get("jsonrpc") != "2.0":
        return {"jsonrpc": "2.0", "id": None, "error": {"code": -32600, "message": "Invalid Request"}}
    if "id" not in msg:
        return None  # notification (e.g. notifications/initialized): nothing to answer
    mid = msg["id"]
    params = msg.get("params") or {}
    try:
        if not isinstance(params, dict):
            raise RpcError(-32602, "params must be an object")
        result = handle(msg.get("method"), params)
        result["resultType"] = "complete"
        result["_meta"] = {"io.modelcontextprotocol/serverInfo": SERVER_INFO}
        return {"jsonrpc": "2.0", "id": mid, "result": result}
    except RpcError as e:
        err = {"code": e.code, "message": e.message}
        if e.data is not None:
            err["data"] = e.data
        return {"jsonrpc": "2.0", "id": mid, "error": err}
    except Exception as e:  # never die on one bad request
        sys.stderr.write("gameserver-mcp: %r\n" % e)
        return {"jsonrpc": "2.0", "id": mid, "error": {"code": -32603, "message": str(e)}}


def main():
    sys.stderr.write("gameserver-mcp: serving %s on stdio\n" % GAME)
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            msg = json.loads(line)
        except ValueError:
            respond({"jsonrpc": "2.0", "id": None, "error": {"code": -32700, "message": "Parse error"}})
            continue
        if isinstance(msg, list):
            out = [r for r in (process(m) for m in msg) if r is not None]
            if out:
                respond(out)
        else:
            r = process(msg)
            if r is not None:
                respond(r)


if __name__ == "__main__":
    try:
        main()
    except (KeyboardInterrupt, BrokenPipeError):
        pass
