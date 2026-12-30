#!/usr/bin/env python3
"""Check every game's disk size (CI).

Each games/<game>/game.conf must set GAME_DISK to a whole number of GB, and docs/disk-sizing.md must
have a table row for that game with the same value in its `GAME_DISK` column. See that document for
how the values are chosen.
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
DOC = ROOT / "docs" / "disk-sizing.md"
errors = []

doc_rows = {}
for line in DOC.read_text().splitlines():
    cells = [c.strip() for c in line.strip().strip("|").split("|")]
    if len(cells) >= 2 and cells[1].isdigit():
        doc_rows[cells[0]] = cells[1]

games = sorted(p.parent.name for p in (ROOT / "games").glob("*/game.conf"))
for game in games:
    where = "games/%s/game.conf" % game
    m = re.search(r'^GAME_DISK=(\S+)$', (ROOT / "games" / game / "game.conf").read_text(), re.M)
    if not m or not m.group(1).isdigit():
        errors.append("%s: GAME_DISK must be a whole number of GB" % where)
        continue
    title = re.search(r'^TITLE="(.*)"$', (ROOT / "games" / game / "game.conf").read_text(), re.M).group(1)
    row = doc_rows.get(title)
    if row is None:
        errors.append("docs/disk-sizing.md: no table row for '%s' (%s)" % (title, game))
    elif row != m.group(1):
        errors.append("docs/disk-sizing.md: %s is %s GB there but GAME_DISK=%s in %s"
                      % (title, row, m.group(1), where))

if errors:
    print("\n".join(errors))
    sys.exit(1)
print("disk sizes OK: %d games" % len(games))
