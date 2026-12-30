#!/usr/bin/env python3
"""Check every game's disk size (CI).

Each games/<game>/game.conf sets GAME_DISK in whole GB. docs/disk-sizing.md has one table row per
game: Game | GAME_DISK | Need | Parts | Source. The check fails if a game has no row, if the row's
GAME_DISK differs from game.conf, if Parts or Source is empty, or if GAME_DISK is not Need / 0.8
rounded up to a multiple of 5 GB.
"""
import math
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
DOC = ROOT / "docs" / "disk-sizing.md"
errors = []

rows = {}
for line in DOC.read_text().splitlines():
    if not line.startswith("|") or line.startswith("|---"):
        continue
    cells = [c.strip() for c in line.strip().strip("|").split("|")]
    if len(cells) == 5 and cells[1].isdigit():
        rows[cells[0]] = cells

games = sorted(p.parent.name for p in (ROOT / "games").glob("*/game.conf"))
for game in games:
    conf = (ROOT / "games" / game / "game.conf").read_text()
    where = "games/%s/game.conf" % game
    disk = re.search(r'^GAME_DISK=(\S+)$', conf, re.M)
    title = re.search(r'^TITLE="(.*)"$', conf, re.M)
    if not disk or not disk.group(1).isdigit() or not title:
        errors.append("%s: needs TITLE and GAME_DISK as a whole number of GB" % where)
        continue
    disk = int(disk.group(1))
    row = rows.get(title.group(1))
    if row is None:
        errors.append("docs/disk-sizing.md: no table row for '%s' (%s)" % (title.group(1), game))
        continue
    _, doc_disk, need, parts, source = row
    if int(doc_disk) != disk:
        errors.append("docs/disk-sizing.md: %s says %s GB but GAME_DISK=%d in %s"
                      % (title.group(1), doc_disk, disk, where))
    try:
        need_gb = float(need)
    except ValueError:
        errors.append("docs/disk-sizing.md: %s Need '%s' is not a number" % (title.group(1), need))
        continue
    if not parts or not source:
        errors.append("docs/disk-sizing.md: %s must state its Parts and Source" % title.group(1))
    limit = need_gb / 0.8
    smallest = math.ceil(limit / 5) * 5
    if disk != smallest:
        errors.append("docs/disk-sizing.md: %s GAME_DISK=%d; Need %.2f / 0.8 = %.2f GB rounds up to %d GB"
                      % (title.group(1), disk, need_gb, limit, smallest))

if errors:
    print("\n".join(errors))
    sys.exit(1)
print("disk sizes OK: %d games" % len(games))
