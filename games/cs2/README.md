# Counter-Strike 2

Use the main command from the [top-level README](../../README.md) and pick `cs2` when asked (or set `var_game="cs2"`).

- LXC name: `gameserver-cs2-<servername>` (enter your own name or leave empty for a random server name)
- Ports to forward: 27015/tcp 27015/udp
- Passwords asked on first launch (all mandatory, blank = random): CS2_PW (Server), CS2_RCONPW (RCON), SRCDS_TOKEN (Steam Game Server Login Token)
- Files: `game.conf` (name, passwords, default resources), `docker-compose.yml`, `passwords.env` (template), `install-server-commands.sh`
