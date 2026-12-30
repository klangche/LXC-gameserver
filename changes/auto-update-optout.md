Type: enhancement
Summary: Auto-update (update the game when no one is playing) is on by default; the installer asks once (Enter = on), var_autoupdate=no skips it. Valheim uses a UDP-traffic player check (private servers do not answer A2S) and the image's own updater is turned off so gameserver-auto-update is the only updater. gameserver-update-lxc keeps SERVER_PUBLIC (and other settings the new compose reads from .env) from the old setup, and stops if it cannot read them.
Breaking: no
