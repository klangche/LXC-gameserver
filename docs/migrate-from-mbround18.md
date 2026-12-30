# Moving a game server from an older Docker image to the repository image

Some servers were set up with other Docker images before this repository existed. This guide
describes how such a server was moved to the repository image without losing the world, using
Valheim as the example. The same order applies to other games. Test it on a copy first.

## What differs between the images

- The image, the volumes (where saves and game files sit), and the names of the environment
  variables differ. Example: an older Valheim image used `NAME`, `WORLD`, `PASSWORD` and `PUBLIC`,
  and the repository image uses `SERVER_NAME`, `WORLD_NAME`, `SERVER_PASS` and `SERVER_PUBLIC`.
- The world lives in the folder `worlds_local/<world>/`. The repository profile expects that same
  name under `/config`. The world folder format is the newer one: one folder per world with chunk
  files and a `_main.<save>.ok` marker. Older `.db` files next to it are not the active save.
- Old command stubs such as `/usr/local/bin/update` can hide the commands of the Proxmox VE
  community-scripts helper. See `gameserver-check`.

## Order that keeps peak disk use low

Root disks in LXC containers are often small (14 GB in our test). Do not keep the old game
files, the old image and the new game download on disk at the same time.

1. **Save and stop.** Use `docker stop -t 240 <container>`, not `docker compose stop` with a short
   grace period. Confirm that a new `_main.<save>.ok` is written. A stop that is killed after the
   grace period writes nothing.
2. **Copy the world** into the new layout and verify the file count and the marker file.
3. **Remove what can be downloaded again**: old game files, the old image, and unused Docker data
   (`docker image prune -a`). Keep the world copy and the configuration.
4. **Move other large data** out of the container, such as old automatic backups, to another
   machine, and verify the copies with checksums before deleting them.
5. **Start the new image.** Sample disk usage while it downloads.

In our test this order kept the peak at about 47 % of a 14 GB disk, against 98 % for a download
started with the old files still in place. That download also failed with "No space left on
device" and had to be restarted.

## Old shell lines that break scp and rsync

Older installations sometimes added lines like `valheim-help` and `alias help="valheim-help"` to
`/root/.bashrc`. They print a command list whenever a shell starts, including non-interactive
`ssh host command` calls. Then `scp` fails with "Received message too long", and `rsync` fails
with "multiplex buffer overflow". The repository installer removes lines of this exact form and
keeps a backup as `/root/.bashrc.before-gameserver-<time>`.

## Where the world is read from (check before and after the move)

The game reads its world from the folder given by `saveDirectory` in its active config, relative to
the server folder. Do not assume `game/savegame`.

- Enshrouded: the server folder is `/opt/enshrouded/game/server`, the config is
  `game/server/enshrouded_server.json`, and the world is `game/server/savegame` (the image default
  `./savegame`, set with `SERVER_SAVE_DIR`). The backup takes `saveDirectory` from that config and
  uses the image default when the config has none. It refuses to back up when no world is found.
- Valheim: `/config/worlds_local`. Minecraft: `/data/$LEVEL` (default `world`).

Compare the world on the old and the new server, at the place the game reads, with the same
command. The checksum and the size must match:

```
cd <folder the game reads>    # e.g. /opt/enshrouded/game/server
find savegame -type f -print0 | LC_ALL=C sort -z | xargs -0 sha256sum | sha256sum
du -sb savegame
```

Do this before the move (old server, stopped) and after it (new server, stopped). If the numbers
differ, do not start the new server; keep the old files and check the path first.

## Checks after the move

- The log shows the expected world and save number. The world must be the newest save, not a new
  world with the same name.
- The server accepts connections.
- `gameserver-status`, `gameserver-versions`, `gameserver-mcp test` answer.
- `update` may be the community-scripts helper, and `gameserver-update` updates the game. Check
  with `command -v update` and `command -v gameserver-update`.
- The old files are kept with a `.<old-name>-old` suffix until the new server has run cleanly.

## Rolling back

Keep the old compose file and the old environment file under a suffix such as `-old`. Stop the
new container with `docker stop -t 240`, copy the newest save back to the old layout, and start
the old compose file again. The old game files must download again, so allow time and disk space.
A Proxmox backup taken before the move is the complete restore point.

For Enshrouded the way back is the Proxmox backup, not the old image. In a test the old image was
removed, and after its game files were deleted it started but did not download the game again.
So do not delete the old game files until the new server has run in the game, and keep the
Proxmox backup until then.

## Enshrouded roles and server name

- The server name follows `SERVER_NAME` in `.env` at every start. The image writes it into
  `game/server/enshrouded_server.json` (on the host under `/opt/enshrouded`), so a restart with a different `.env` changes the name.
- The image writes roles from `SERVER_ROLE_<n>_*` variables. Roles that are not in the environment
  keep what the JSON file already has. Set all roles in the environment (0 to 3 in the repo
  profile, Visitor is role 3) so that a fresh install gets them too.
- Passwords are compared by hash after a move, not printed. A role's password can be missing in
  the new environment while the old JSON still has it. Check each role after the move.

## Timeouts

Commands that call `docker inspect` in a loop, such as the auto-update timer, use `timeout` so
that a hung Docker daemon cannot hang the timer.
