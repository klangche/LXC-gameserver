#!/usr/bin/env python3
"""Check every game's password description (CI).

Each games/<game>/profile.conf must either list its password fields in PASSWORD_FIELDS
("Name|KEY,Name|KEY") or say PASSWORDS_NONE=1. The KEYs must match the mandatory passwords in
games/<game>/game.conf and the keys in games/<game>/passwords.env. Each profile must also name
the official documentation it was checked against in PASSWORD_SOURCE (an https URL).
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
errors = []


def values(text, name):
    m = re.search(r'^%s=(.*)$' % name, text, re.M)
    return m.group(1).strip().strip('"') if m else None


for profile in sorted((ROOT / "games").glob("*/profile.conf")):
    game = profile.parent.name
    text = profile.read_text()
    where = "games/%s/profile.conf" % game
    fields = values(text, "PASSWORD_FIELDS")
    none = values(text, "PASSWORDS_NONE")
    source = values(text, "PASSWORD_SOURCE")
    if not source or not source.startswith("https://"):
        errors.append("%s: PASSWORD_SOURCE must be the https URL of the official docs" % where)
    if none == "1" and not fields:
        pass
    elif fields:
        names = []
        keys = []
        for entry in fields.split(","):
            if "|" not in entry:
                errors.append("%s: bad entry '%s' (want Name|KEY)" % (where, entry))
                continue
            name, key = entry.split("|", 1)
            if not name.strip() or not key.strip():
                errors.append("%s: empty name or key in '%s'" % (where, entry))
            names.append(name.strip())
            keys.append(key.strip())
        if len(set(keys)) != len(keys):
            errors.append("%s: a key is listed twice" % where)
        game_conf = (ROOT / "games" / game / "game.conf").read_text()
        conf_keys = set(re.findall(r'"([A-Z0-9_]+)\|', game_conf))
        if conf_keys != set(keys):
            errors.append("%s: PASSWORD_FIELDS keys %s differ from game.conf PASSWORDS %s"
                          % (where, sorted(keys), sorted(conf_keys)))
        env_keys = set(re.findall(r'^([A-Z0-9_]+)=', (ROOT / "games" / game / "passwords.env").read_text(), re.M))
        if not set(keys) <= env_keys:
            errors.append("%s: keys missing from passwords.env: %s" % (where, sorted(set(keys) - env_keys)))
    else:
        errors.append("%s: list PASSWORD_FIELDS, or set PASSWORDS_NONE=1 if the game has no passwords" % where)

if errors:
    print("\n".join(errors))
    sys.exit(1)
print("profiles OK: %d games" % len(list(ROOT.glob("games/*/profile.conf"))))
