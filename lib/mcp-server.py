#!/usr/bin/env python3
"""gameserver-mcp: MCP server (stdio) for AI assistants, in "code mode".

Instead of one tool per action (13 tool definitions that the model reads on every turn), the
server offers two tools, the same shape as Cloudflare's Code Mode:

  search_api(query)  find the functions of the typed API `gs` (signatures and one-line docs)
  run_code(code)     run a short Python script that calls `gs.<function>()` and prints the result

Only the gs API is reachable from the script: no imports, no files, no shell. Every gs function
runs one of the gameserver-* commands, exactly as typing it would. Passwords are never read.

Started over SSH by the AI client:  ssh -T root@<lxc-ip> gameserver-mcp serve
Standard library only (python3 is already installed on every LXC).

Protocol: MCP 2026-07-28 (server/discover, version in _meta) and the older initialize handshake.
"""
import builtins
import contextlib
import inspect
import io
import json
import os
import re
import signal
import subprocess
import sys

SERVER_NAME = "lxc-gameserver"
SERVER_VERSION = "2.0.0"
SUPPORTED = ["2026-07-28", "2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
STATELESS = "2026-07-28"
LIB = "/usr/local/lib/gameserver"
BIN = "/usr/local/bin"
CONF = "/etc/gameserver.conf"
MAX_OUTPUT = 30000
CODE_TIMEOUT = 900  # seconds for one run_code call (an update can take a while)
ANSI = re.compile(r"\x1b\[[0-9;?]*[A-Za-z]|\r")


class GsError(RuntimeError):
    """A gameserver command failed (exit code != 0). The message holds its output."""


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


def run(argv, timeout):
    env = dict(os.environ, GS_NO_BANNER="1", TERM="dumb", NO_COLOR="1",
               PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin")
    try:
        p = subprocess.run(argv, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                           stderr=subprocess.STDOUT, timeout=timeout, env=env)
        out, code = p.stdout.decode("utf-8", "replace"), p.returncode
    except subprocess.TimeoutExpired as e:
        out = (e.stdout or b"").decode("utf-8", "replace") + "\n[stopped after %d seconds]" % timeout
        code = 124
    except OSError as e:
        out, code = "cannot run %s: %s" % (argv[0], e), 127
    return code, ANSI.sub("", out).strip()


def cmd(name, *args, timeout=120):
    """Run a gameserver-* command; return its output, raise GsError on failure."""
    code, out = run([os.path.join(BIN, name)] + [str(a) for a in args], timeout)
    if code != 0:
        raise GsError("%s exited with code %d:\n%s" % (name, code, out))
    return out


def lib(func, *args, timeout=60):
    script = '. %s/common.sh && %s "$@"' % (LIB, func)
    code, out = run(["bash", "-c", script, "gameserver-mcp"] + [str(a) for a in args], timeout)
    if code != 0:
        raise GsError("%s exited with code %d:\n%s" % (func, code, out))
    return out


def need_bool(name, value):
    if not isinstance(value, bool):
        raise TypeError("%s must be True or False" % name)


def need_int(name, value, low, high):
    if not isinstance(value, int) or isinstance(value, bool) or not low <= value <= high:
        raise TypeError("%s must be a whole number from %d to %d" % (name, low, high))


class GameServerApi:
    """The typed API that run_code scripts call as `gs.<name>(...)`. Each method is documented
    by search_api. Methods that change the server say so in their doc line."""

    def status(self):
        """Container/service status and the last log lines."""
        return cmd("gameserver-status")

    def players(self):
        """Number of players online right now, or None if unknown. Check before stop/restart/update."""
        try:
            out = lib("gs_au_players", timeout=20).strip()
        except GsError:  # no player query for this game, or the server is not answering
            return None
        return int(out) if out.isdigit() else None

    def server_log(self, lines=100):
        """Last `lines` lines of the game server log (1..1000). Not live."""
        need_int("lines", lines, 1, 1000)
        return lib("gs_logtail", lines, timeout=60)

    def versions(self):
        """Installed vs latest game version. Contacts Docker Hub or Steam."""
        return cmd("gameserver-versions", timeout=300)

    def check(self):
        """Check the gameserver-* commands and startup files for problems. Changes nothing."""
        return cmd("gameserver-check")

    def auto_update_status(self):
        """Automatic game update settings and the last auto-update log lines."""
        return (cmd("gameserver-auto-update", "status") + "\n\n=== log ===\n"
                + cmd("gameserver-auto-update", "log"))

    def auto_update(self, enabled):
        """CHANGES: switch automatic game updates on (True) or off (False)."""
        need_bool("enabled", enabled)
        return cmd("gameserver-auto-update", "on" if enabled else "off")

    def start(self):
        """CHANGES: start the game server."""
        return cmd("gameserver-start", timeout=600)

    def stop(self):
        """CHANGES: stop the game server. Players are disconnected."""
        return cmd("gameserver-stop", timeout=600)

    def restart(self):
        """CHANGES: restart the game server. Players are disconnected."""
        return cmd("gameserver-restart", timeout=600)

    def backup(self):
        """CHANGES: savegame backup into the game folder's backups/."""
        return cmd("gameserver-backup", timeout=1800)

    def update(self):
        """CHANGES: back up the savegame, update the game and restart. Takes minutes; players are disconnected."""
        return cmd("gameserver-update", timeout=3600)

    def update_lxc(self, apply=False):
        """Preview (apply=False, default) or apply (apply=True) an update of this LXC's commands
        from Git. Game data, passwords and settings are kept; it backs up and rolls back on failure.
        CHANGES only when apply=True."""
        need_bool("apply", apply)
        if apply:
            return cmd("gameserver-update-lxc", "--yes", timeout=3600)
        return cmd("gameserver-update-lxc", "--dry-run", timeout=600)


GS = GameServerApi()


def api_entries():
    """(signature, doc) for every public method of the API, in definition order."""
    out = []
    for name, fn in vars(GameServerApi).items():
        if name.startswith("_") or not callable(fn):
            continue
        sig = str(inspect.signature(fn)).replace("(self, ", "(").replace("(self)", "()")
        out.append(("gs.%s%s" % (name, sig), (fn.__doc__ or "").strip()))
    return out


def search_api(query):
    words = (query or "").strip().lower().split()
    hits = [(s, d) for s, d in api_entries()
            if not words or any(w in (s + " " + d).lower() for w in words)]
    if not hits:
        return "No function matches '%s'. Call search_api with no query for the whole API." % query
    return "\n".join("%s\n    %s" % (s, d) for s, d in hits)


SAFE_BUILTINS = {n: getattr(builtins, n) for n in (
    "print", "len", "range", "str", "int", "float", "bool", "list", "dict", "set", "tuple",
    "sorted", "min", "max", "sum", "enumerate", "zip", "any", "all", "isinstance", "repr",
    "round", "abs", "Exception", "RuntimeError", "ValueError", "TypeError", "KeyError",
    "None", "True", "False")}


class _Timeout(Exception):
    pass


def _on_alarm(signum, frame):
    raise _Timeout()


def run_code(code):
    """Returns (text, is_error). Script errors are shown to the model; the server keeps running."""
    if not isinstance(code, str) or not code.strip():
        raise TypeError("code must be a non-empty string")
    buf = io.StringIO()
    scope = {"__builtins__": dict(SAFE_BUILTINS), "gs": GS}
    old = signal.signal(signal.SIGALRM, _on_alarm)
    signal.alarm(CODE_TIMEOUT)
    error = None
    try:
        with contextlib.redirect_stdout(buf):
            exec(compile(code, "<run_code>", "exec"), scope)
    except _Timeout:
        error = "stopped: the script ran longer than %d seconds" % CODE_TIMEOUT
    except Exception as e:
        error = "%s: %s" % (type(e).__name__, e)
    finally:
        signal.alarm(0)
        signal.signal(signal.SIGALRM, old)
    text = buf.getvalue().rstrip()
    if len(text) > MAX_OUTPUT:
        text = "[... %d characters cut ...]\n" % (len(text) - MAX_OUTPUT) + text[-MAX_OUTPUT:]
    if error:
        text = (text + "\n" if text else "") + "Error " + error
    return text or "(no output: use print() to return a value)", error is not None


INSTRUCTIONS = (
    "Manages the %s game server in this LXC. Two tools: search_api finds the functions of the "
    "typed API `gs`; run_code runs a short Python script that calls them and prints the result. "
    "Write one script per task instead of many calls. Read-only functions are always safe. "
    "Functions marked CHANGES act at once: check gs.players() and tell the user before stop, "
    "restart or update. Passwords are not available." % GAME
)

TOOLS = [
    {"name": "search_api",
     "title": "Search the game server API",
     "description": "Find functions of the game server API `gs` (signatures and what they do). "
                    "Call with no query for the whole API. Use it before run_code if unsure.",
     "inputSchema": {"type": "object", "properties": {
         "query": {"type": "string", "description": "Words to look for, e.g. 'log' or 'update'"}},
         "additionalProperties": False},
     "annotations": {"title": "Search the game server API", "readOnlyHint": True,
                     "destructiveHint": False, "idempotentHint": True, "openWorldHint": False}},
    {"name": "run_code",
     "title": "Run a script against the game server",
     "description": "Run a short Python script. It can call gs.<function>() from search_api, use "
                    "print() for results, and loop or branch. No imports, files or shell. "
                    "Functions marked CHANGES act immediately. A script may run up to %d seconds."
                    % CODE_TIMEOUT,
     "inputSchema": {"type": "object", "properties": {
         "code": {"type": "string", "description": "Python script; use print() to return results"}},
         "required": ["code"], "additionalProperties": False},
     "annotations": {"title": "Run a script against the game server", "readOnlyHint": False,
                     "destructiveHint": True, "idempotentHint": False, "openWorldHint": True}},
]


def call_tool(params):
    name = params.get("name")
    args = params.get("arguments") or {}
    if not isinstance(args, dict):
        raise ValueError("arguments must be an object")
    if name == "search_api":
        text, err = search_api(args.get("query", "")), False
    elif name == "run_code":
        try:
            text, err = run_code(args.get("code"))
        except TypeError as e:
            text, err = str(e), True
    else:
        raise LookupError("unknown tool: %s" % name)
    return {"content": [{"type": "text", "text": text}], "isError": err}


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
                "capabilities": CAPABILITIES, "serverInfo": SERVER_INFO, "instructions": INSTRUCTIONS}
    if method == "server/discover":
        return {"supportedVersions": SUPPORTED, "capabilities": CAPABILITIES,
                "instructions": INSTRUCTIONS, "ttlMs": 3600000, "cacheScope": "private"}
    if method == "ping":
        return {}
    if method == "tools/list":
        return {"tools": TOOLS, "ttlMs": 3600000, "cacheScope": "private"}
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
