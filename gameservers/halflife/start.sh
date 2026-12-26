#!/bin/bash
set -e

# Half-Life multiplayer (deathmatch) dedicated server (HLDS, GoldSrc, native 32-bit
# Linux). Settings come from valve_downloads/bipops.cfg (HALFLIFE_* env vars,
# rendered by configure-game); passwords are never on the command line.
exec /gameservers/_hlds/hlds-start.sh valve \
  "${HALFLIFE_PORT:-27015}" "${HALFLIFE_MAP:-crossfire}" "${HALFLIFE_MAXPLAYERS:-16}"
