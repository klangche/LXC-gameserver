# Disk sizing per game

Each game's `GAME_DISK` in `games/<game>/game.conf` is the container root disk in GB that the installer
asks for by default. Only new installs use it; existing containers keep their size.

CI runs `tools/check-disk.py`. It fails if a game has no row here, if the `GAME_DISK` in its row differs
from `game.conf`, if the row has no parts or source, or if `GAME_DISK` is below `Need / 0.8`, or is not the next multiple of 5 GB above it.

## Rule

- **Need** = system and Docker image + game files + world + 3 backups + one update's room, in GB.
- **Margin**: the disk is `Need / 0.8` (at most 80 % full after install), rounded up to the next multiple of 5 GB.
  Proxmox publishes no official free-space percentage. The 80 % figure is common ZFS guidance from
  the Proxmox community, used as a reasoned margin.
- An official minimum is a floor: the disk is never smaller than the figure the publisher gives.
- Shrinking a Proxmox disk is hard, so keep each default as small as the rule allows.
- Updates may need room while old and new game files both exist. Remove old re-downloadable game files
  first (see `docs/migrate-from-mbround18.md`).

## Table

Source key: **O** = official publisher or image docs. **H** = hosting provider or third party.
**E** = estimate from disk readings on a live server. **assumed** = a planning allowance, not measured.

| Game | GAME_DISK (GB) | Need (GB) | Parts (GB) | Source |
|---|---|---|---|---|
| Enshrouded | 25 | 16.05 | used 14 (E) + backups 0.05 (E) + update room 2 (assumed) | E: live server, disk readings |
| Valheim | 15 | 10.5 | used 9 (E) + backups 0.5 (E) + update room 1 (assumed) | E: live server, disk readings |
| Minecraft (Java) | 30 | 23.2 | image + OS 2 (assumed) + server 0.2 (assumed) + world 5 (H) + backups 15 (H) + update room 1 (assumed) | H: https://wisehosting.com/guides/minecraft-server-storage-requirements (itzg image README has no figure) |
| Rust | 20 | 16 | official 15 GB free (O) + update room 1 (assumed) | O: https://wiki.facepunch.com/rust/creating-a-server |
| Windrose | 45 | 35 | official 35 GB SSD (O), the floor; 35 / 0.8 = 43.75, rounded to 45 | O: https://playwindrose.com/dedicated-server-guide/ |
| Counter-Strike 2 | 85 | 66 | official 65 GB storage (O) + update room 1 (assumed) | O: https://developer.valvesoftware.com/wiki/Counter-Strike_2/Dedicated_Servers (joedwards32 image: 60 GB minimum) |

Notes:

- Enshrouded, Valheim and Minecraft use estimates or third-party figures. Check them on a real server
  before relying on the default.
- Rust's official figure is free space, and does not say whether backups are included. Rust backups are
  small, so they are not added separately.
- Windrose's official 35 GB is much more than the server depot (about 3 GB, per a third-party article).
  It is kept as the floor because the publisher states it.
- Changing a default does not resize an existing container.

## Adding a new game

1. Add `GAME_DISK` to `games/<game>/game.conf`.
2. Add a row here with the Need, the parts that make it up (each marked O, H, E or assumed) and a source.
3. Run `python3 tools/check-disk.py`.
