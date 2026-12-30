# Enshrouded

Use the main command from the [top-level README](../../README.md) and pick `enshrouded` when asked (or set `var_game="enshrouded"`).

- LXC name: `gameserver-enshrouded-<servername>` (enter your own name or leave empty for a random server name)
- Ports to forward: 15636/udp 15637/udp
- Passwords asked on first launch (all mandatory, blank = random): SERVER_ROLE_0_PASSWORD (Admin password), SERVER_ROLE_1_PASSWORD (Friend password), SERVER_ROLE_2_PASSWORD (Guest password)
- Files: `game.conf` (name, passwords, default resources), `docker-compose.yml`, `passwords.env` (template), `install-server-commands.sh`
