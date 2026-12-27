#!/bin/bash
set -e

# Half-Life: Opposing Force multiplayer (deathmatch and Capture the Flag) dedicated
# server (HLDS, GoldSrc, native 32-bit Linux). Settings come from
# gearbox_downloads/bipops.cfg (OPFOR_* env vars, rendered by configure-game);
# passwords are never on the command line. Each map picks its own mode: maps
# whose world sets "defaultctf" (op4ctf_*, op4cp_park) run Capture the Flag.

MAP="${OPFOR_MAP:-op4_bootcamp}"

exec /gameservers/_hlds/hlds-start.sh gearbox \
  "${OPFOR_PORT:-27015}" "$MAP" "${OPFOR_MAXPLAYERS:-16}"
