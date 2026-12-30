# Disk sizing per game

Each game's `GAME_DISK` in `games/<game>/game.conf` is the container root disk in GB that the installer
asks for by default. CI (`tools/check-disk.py`) fails if a game has no row here, or if the row's disk
size differs from its `game.conf`.

## Rule

- **Need** = system and Docker images + game files + world/saves + 3 backups + room for one update.
- **Margin**: keep the disk at or below **80 % full** after install. Proxmox does not publish an official
  recommended free-space percentage. The 80 % figure is common ZFS guidance from the Proxmox community,
  used here as a reasoned margin, not an official Proxmox rule.
- Shrinking a disk is hard in Proxmox, so size as small as the rule allows while staying under 80 %.
- Updates can need extra space while old and new game files both exist. Remove old re-downloadable
  game files before an update (see `docs/migrate-from-mbround18.md`).

## Table

Source key: **M** = measured on a live server. **E** = estimate from disk percentages and free space.
**O** = official or publisher figure (URL given). **H** = figure from a hosting provider, not the
developer. **U** = not found; the current value is kept and unverified.

| Game | `GAME_DISK` (GB) | Used (GB) | Figure | Source |
|---|---|---|---|---|
| Enshrouded | 30 | about 14 | E: about 14 GB with no old leftovers, 18 MB per backup | live server (estimate) |
| Valheim | 20 | about 9 | E: about 9 GB, 181 MB per backup | live server (estimate) |
| Minecraft (Java) | 20 | n/a | U: no figure in the itzg image README; kept at 20 | https://github.com/itzg/docker-minecraft-server |
| Rust | 40 | n/a | U: no official figure found; kept at 40 | searched Facepunch wiki and Steam listings |
| Windrose | 50 | n/a | H: 50 GB NVMe for up to 8 players (35 to 50 GB SSD for 2 to 4) | https://dathost.com/blog/windrose-dedicated-server-requirements |
| Counter-Strike 2 | 90 | n/a | O: Storage 65 GB recommended, download about 60 GB | https://developer.valvesoftware.com/wiki/Counter-Strike_2/Dedicated_Servers |

Notes:

- CS2 was 60. Its official recommended storage is 65 GB, so 60 is too small. A 90 GB disk keeps the
  game at about 72 % of the disk, under the 80 % margin, with room for backups and updates. 80 GB would
  give 64 GB at 80 %, which is below 65 GB.
- Windrose was 40. The hosting provider's figure for 8 players is 50 GB.
- Minecraft and Rust have no figure yet. Verify them on a real server before relying on the default.

## Adding a new game

1. Add `GAME_DISK` to `games/<game>/game.conf`.
2. Add a row to the table above with its figures and source.
3. Run `python3 tools/check-disk.py` and fix any reported mismatch.
