# LXC-gameserver

One-line Proxmox VE scripts that create a ready-to-play game server in an LXC container. Style and idea follow the [community-scripts](https://community-scripts.org/) helper scripts (`var_cpu`, `var_ram`, `var_disk`, `var_os`).

Every LXC is created by the community-scripts Docker helper, so it gets **Docker** (so you can add more containers later), a Docker-based game server, and the same set of management commands. They all start with `gameserver-` (type `gameserver-` and press Tab). See [docs/commands.md](docs/commands.md).

The community-scripts helper is used exactly as it is published: this project never changes it or anything it installs in the LXC (for example its own `update` command).

## How to use

Paste this in the **Proxmox VE host shell** (the same line for every game):

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/klangche/LXC-gameserver/main/install.sh)"
```

What happens:

1. **Game**: the shell asks which game (pick a number or type part of the name to filter).
2. **Settings**: CPU, RAM and disk are set for that game, then the community-scripts Docker helper (`ct/docker.sh`) is run with them, e.g. for Enshrouded:
   `var_cpu="4" var_ram="8192" var_disk="30" var_os='debian' bash -c "$(curl -fsSL https://raw.githubusercontent.com/community-scripts/ProxmoxVE/main/ct/docker.sh)"`
   It creates the LXC with Docker. You can still adjust its settings in its own menu.
3. **Servername**: chosen at random, no question asked. Candidates are listed in [`server-names.txt`](server-names.txt); add one name per line to include other breeds or animals. To pick your own, set `var_servername="friends"` before the line.
   - LXC name is always `gameserver-<game>-<servername>`, e.g. `gameserver-valheim-friends` or `gameserver-valheim-whippet`.
   - The in-game server name is the LXC name.
4. **Passwords**: generated at random, no question asked. They are printed at the end and saved in `/opt/<game>/passwords.env` in the LXC. Change them later with `gameserver-password` (opens all of them in nano), then run `gameserver-restart`.
5. **Install**: the game server and the `gameserver-*` commands are installed in the LXC and started.
6. **AI assistant**: the installer ends by showing how to connect Claude (or another MCP client) to the server. See [AI assistants (MCP)](#ai-assistants-mcp).

**Already have game LXCs?** Run the same line again. It lists the `gameserver-*` LXCs on the host and asks: install a new server, or update an existing one. Updating never touches game data, `passwords.env`, `.env` or settings: it takes a Proxmox snapshot first (if the storage supports it), shows a preview, and only then runs `gameserver-update-lxc` (verified backup, automatic rollback). It works for every version that has `/etc/gameserver.conf`; older hand-made LXCs are left alone and pointed to [docs/migrate-existing-lxc.md](docs/migrate-existing-lxc.md). A new server can never reuse the name of an existing LXC.

Optional variables: `var_action` (`new` or `update`), `var_update_ctid` (the LXC to update), `var_snapshot` (`yes`/`no`), `var_game` (skip the question), `var_cpu`, `var_ram`, `var_disk` (override the game's defaults), `var_os`, `var_ctid`, `var_servername`, `var_version`, and any other variable the community-scripts helper accepts.

## Commands in the LXC

Typing `bash`, opening a terminal or logging in shows the list once (`gameserver-help`; `gameserver-help --full` adds arguments and examples). The full reference, including when the list is shown and why the names have a prefix, is in [docs/commands.md](docs/commands.md).

| Command | What it does |
|---------|--------------|
| `gameserver-status`, `gameserver-serverlog`, `gameserver-logs` | server status, live server log, live container log |
| `gameserver-start`, `gameserver-stop`, `gameserver-restart` | control the game server |
| `gameserver-update` | backup + update the game itself |
| `gameserver-versions`, `gameserver-backup` | installed vs latest version, savegame backup |
| `gameserver-password` | edit all passwords in nano (shows field names, never values), then `gameserver-restart` |
| `gameserver-auto-update [on\|off\|status\|log]` | automatic game updates (see below) |
| `gameserver-update-lxc [--dry-run]` | update these commands from this repository; game data is kept |
| `gameserver-check` | find command conflicts and startup-file problems |
| `gameserver-mcp [setup\|serve\|test]` | MCP server for AI assistants; no argument = how to connect one |
| `gameserver-help [--full]` | the list (also `lxc-gameserver-help`) |

## Auto-update

Type `gameserver-auto-update` in the LXC shell. It shows the current settings and asks:

1. **Auto-update**: ON → switch it OFF? / OFF → switch it ON?
2. **Update even if players are online**: ON → switch it OFF? / OFF → switch it ON? ON = update even while people are playing; OFF = wait until no one has been online for the minutes in question 3.
3. **Update after how many minutes with no players online?** Only asked when question 2 is OFF. When it is ON, the server updates as soon as an update is found.

Defaults on a new server: auto-update **ON**, update even if players are online **OFF**, update after **10** minutes with no players online. Re-running the install keeps your own settings.

The installer asks "Auto-update (update the game when no one is playing)? [Y/n]", and Enter means yes. To install with it **off** without the question, put `var_autoupdate=no` in front of the Proxmox host line: `var_autoupdate=no bash -c "$(curl -fsSL ...)"`. Turn it on later with `gameserver-auto-update on`.

When auto-update is on, a systemd timer (`gameserver-autoupdate.timer`) runs every minute. Every 30 minutes (`CHECK_EVERY` in `/etc/gameserver-autoupdate.conf`) it looks for a newer Docker image, a newer Steam build or a newer Minecraft release. When one is found it runs `gameserver-update` (backup first), right away or once the server has been empty for the chosen number of minutes. The player count comes from a Steam server query (A2S) on the game's query port, or from `rcon-cli list` for Minecraft. Valheim servers that are not public (`SERVER_PUBLIC=false`) do not answer A2S, so for them the count is UDP traffic to the game ports instead (at most 10 packets per minute = empty; a few stray packets do not count). When the count cannot be read, the update waits. Servers you stopped yourself are left alone.

Also: `gameserver-auto-update on`, `off`, `status` and `log` (log file: `/var/log/gameserver-autoupdate.log`).

## Updating the LXC (gameserver-update-lxc)

`gameserver-update-lxc` updates the commands and `docker-compose.yml` of an installed LXC from this repository. It refuses unexpected branches and remotes, stops on local changes, backs up and verifies first, and keeps all game data, `passwords.env`, `.env` and settings. It restarts only when the compose file changed, and rolls back by itself if something fails. Start with `gameserver-update-lxc --dry-run`. Details, exit codes and rollback: [docs/update-lxc.md](docs/update-lxc.md). LXCs set up before it existed: [docs/migrate-existing-lxc.md](docs/migrate-existing-lxc.md).

## AI assistants (MCP)

Every LXC has `gameserver-mcp`, an [MCP](https://modelcontextprotocol.io) server that lets Claude or another AI assistant manage the game server (status, players, log, start/stop/restart, backup, update, auto-update, LXC update). It uses **code mode** (the approach of [Cloudflare's Code Mode](https://blog.cloudflare.com/code-mode-mcp/)): the server offers only two tools, `search_api` and `run_code`. The assistant looks up the functions of a small typed API `gs` and writes one short script that calls them, so a whole task costs one or two calls and very few tokens. Scripts run sandboxed: only `gs` is reachable, with no imports, files or shell. Passwords are never read.

The assistant starts it over SSH, so there is no open port and access is your SSH key. Type `gameserver-mcp` in the LXC (it also appears in the login menu and at the end of the install) for the exact lines with your IP:

```bash
ssh-copy-id root@<lxc-ip>                                   # once, from the computer with the AI client
claude mcp add gameserver-valheim-friends -- ssh -T root@<lxc-ip> gameserver-mcp serve   # Claude Code
```

Claude Desktop, Cursor, VS Code and other clients (JSON config):

```json
{ "mcpServers": { "gameserver-valheim-friends": { "command": "ssh", "args": ["-T", "root@<lxc-ip>", "gameserver-mcp", "serve"] } } }
```

**Connect in 3 steps** (`gameserver-mcp` in a terminal in the LXC shows this with your own address filled in):

1. In Terminal on your computer, make a key and print it: `ssh-keygen -t ed25519 -f ~/.ssh/gameserver -N ""`, then `cat ~/.ssh/gameserver.pub`.
2. In the Proxmox web console for the LXC (not SSH, no password needed), paste the line from step 1: `mkdir -p /root/.ssh && chmod 700 /root/.ssh`, then `echo '<public key line>' >> /root/.ssh/authorized_keys && chmod 600 /root/.ssh/authorized_keys`. If SSH is not installed, run `apt-get install -y openssh-server && systemctl enable --now ssh` in the same console.
3. In Terminal on your computer, add the server to your AI client and test it: `claude mcp add <name> -- ssh -i ~/.ssh/gameserver -o IdentitiesOnly=yes -T root@<lxc-ip> gameserver-mcp serve`, then `ssh -i ~/.ssh/gameserver -T root@<lxc-ip> gameserver-mcp test` (prints JSON, no password).

No SSH in the LXC? Use the Proxmox host instead: `ssh -T root@<proxmox-ip> pct exec <CTID> -- gameserver-mcp serve`. Check it with `gameserver-mcp test`. It speaks MCP 2026-07-28 and the older 2024-11-05 to 2025-11-25 handshake, and needs only Python 3 (already installed).

Example script an assistant might run:

```python
print(gs.status())
if gs.players() == 0:
    gs.update()
    print("updated")
else:
    print("players online, update postponed")
```

### Optional filesystem MCP container

The installer does not add a separate filesystem MCP container unless you set `var_mcp=yes`. When added, it runs next to the game in the LXC ([mcp/docker-compose.yml](mcp/docker-compose.yml)) and exposes raw file access to `/opt` (game compose files, passwords, configs) over streamable HTTP at `http://<lxc-ip>:8000/mcp`. There is **no authentication**: keep it on a trusted LAN and never forward port 8000. For managing the server, `gameserver-mcp` above is the safer choice.

## Games

| Game | Folder | Passwords asked | Ports |
|------|--------|-----------------|-------|
| Enshrouded | [games/enshrouded](games/enshrouded) | SERVER_ROLE_0_PASSWORD (Admin), SERVER_ROLE_1_PASSWORD (Friend), SERVER_ROLE_2_PASSWORD (Guest) | 15636-15637/udp |
| Valheim | [games/valheim](games/valheim) | SERVER_PASS (server password, min 5 chars) | 2456-2458/udp |
| Windrose | [games/windrose](games/windrose) | SERVER_PASSWORD (server password) | 7777/udp+tcp, 7778/udp |
| Minecraft (Java) | [games/minecraft](games/minecraft) | RCON_PASSWORD (RCON password) | 25565/tcp |
| Rust | [games/rust](games/rust) | RUST_RCON_PASSWORD (RCON password) | 28015/udp, 28016/tcp, 28082/tcp |
| Counter-Strike 2 | [games/cs2](games/cs2) | CS2_PW (server password), CS2_RCONPW (RCON password), SRCDS_TOKEN (Steam GSLT token) | 27015/tcp+udp |

Disk sizes, the 80 % margin and the figures per game are in [docs/disk-sizing.md](docs/disk-sizing.md). A new game needs a row there that matches its `GAME_DISK`; `tools/check-disk.py` checks this in CI.

Notes: Counter-Strike 2 needs a Steam [Game Server Login Token](https://steamcommunity.com/dev/managegameservers) (app 730). Game images are community-maintained; check their documentation if an environment variable changes. Forward the listed ports on your router.

## Folder layout

```
games/<game>/
  game.conf                    name, passwords, default CPU/RAM/disk (read by install.sh)
  profile.conf                 /etc/gameserver.conf for this game (paths, container, player query)
  docker-compose.yml           the game server
  passwords.env                password template (filled in on first launch)
  install-server-commands.sh   GENERATED: installs the commands inside the LXC
  README.md                    game info
lib/                           shared source of the commands (common.sh, update-lxc.sh, shell-init.sh,
                               gsquery.py, mcp-server.py, installer.sh = template of install-server-commands.sh)
tools/build-commands.py        generates games/*/install-server-commands.sh from lib/ + profile.conf
tools/lxc-inspect.sh           read-only inventory of an LXC (before a migration)
tests/                         sandboxed tests: install.sh (new + update) on a fake Proxmox, MCP, shell startup, update-lxc (tests/run.sh)
docs/                          commands, update-lxc, migrating an existing LXC
mcp/docker-compose.yml         optional filesystem MCP container
server-names.txt               random server-name candidates
```

Never edit `games/*/install-server-commands.sh` by hand. Change `lib/` or `profile.conf` and run `python3 tools/build-commands.py`. CI fails if a generated file is out of date. Run the tests with `sudo tests/run.sh` (it needs root for a private mount namespace; the real system is not touched).

Every game folder has its own README with ports, passwords and LXC name.

## Submit a new game

Fork the repo, copy an existing folder in `games/` (e.g. `games/valheim`), adapt it, and open a pull request. [llm.txt](llm.txt) contains exact instructions, so you can also hand it to an LLM and ask it to add your game. Please add the game to the table above.

### Passwords for a new game

Every game must describe its passwords, and CI (`tools/check-profiles.py`) fails without it:

1. In `game.conf`, list every mandatory password as `"KEY|Label"` in `PASSWORDS`. The installer writes them to `passwords.env`.
2. In `profile.conf`, list the same keys as `PASSWORD_FIELDS="Name|KEY,Name|KEY"`. The name is what the menu shows (`password`, banner line).
   A game without passwords says `PASSWORDS_NONE=1` instead.
3. Optional rules: `PASSWORD_MIN=<n>` (minimum length), `PASSWORD_NOT_IN_NAME=1` (not part of the server name).
4. `PASSWORD_SOURCE="https://..."`: the official documentation the fields and rules were checked against. Write a `#` comment under it with what was checked and what was not (for example if a rule is community-documented only).
5. Check the fields against the game's or image's official documentation, not against memory.
   If a source cannot be reached, say so in the pull request.
6. Run `python3 tools/build-commands.py` and `python3 tools/check-profiles.py`.

The password menu, the banner line and the Proxmox installer all read these fields, so a new game gets the same behaviour without its own code.

## License

Free to fork and use, MIT licensed.
