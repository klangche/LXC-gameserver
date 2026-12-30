# Disk sizing per game

Each game's `GAME_DISK` in `games/<game>/game.conf` is the container root disk in GB that the installer
asks for by default. Keep this table in step with those values.

## Rule

- **Need** = system and Docker images + game files + world/saves + 3 backups + room for one update.
- **Margin**: keep the disk at or below **80 % full** after install. Proxmox does not publish an official
  recommended free-space percentage for LXC root disks. The 80 % figure is the common ZFS guidance from
  the Proxmox community, and it is used here as a reasoned margin, not an official Proxmox rule.
- Shrinking a disk is hard in Proxmox, so size as small as the rule allows while staying under 80 %.
- Updates can need extra space while the old and new game files both exist. Remove old re-downloadable
  game files before the update, as in `docs/migrate-from-mbround18.md`.
- A new game must add a row below, with its source of figures stated.

## Table

Source key: **M** = measured on a live server (disk readings), **E** = estimate, **U** = not measured yet.

| Game | `GAME_DISK` (GB) | Used (GB) | Backup per copy | Full | Source |
|---|---|---|---|---|---|
| Enshrouded | 30 | about 14 | 18 MB | about 47 % | M (without old leftovers, live server) |
| Valheim | 20 | about 9 | 181 MB | about 45 % | M (live server) |
| Minecraft (Java) | 20 | not measured | n/a | n/a | U |
| Rust | 40 | not measured | n/a | n/a | U |
| Windrose | 40 | not measured | n/a | n/a | U |
| CS2 | 60 | not measured | n/a | n/a | U |

Values for U rows are the current defaults, not verified. Check them on a real server before
relying on them, and replace the row with an M figure.

## Checking a new value

1. Install the game on a test container.
2. Run `df -h /` for used space, and measure the game and world folders.
3. Estimate 3 backups from one backup's size, and add one update's worth of headroom.
4. Choose the smallest `GAME_DISK` that keeps the used space at or below 80 %.
