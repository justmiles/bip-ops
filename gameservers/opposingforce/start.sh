#!/bin/bash
set -e

# Half-Life: Opposing Force multiplayer (deathmatch and Capture the Flag) dedicated
# server (HLDS, GoldSrc, native 32-bit Linux). Settings come from
# gearbox_downloads/bipops.cfg (OPFOR_* env vars, rendered by configure-game);
# passwords are never on the command line. Each map picks its own mode: maps
# whose world sets "defaultctf" (op4ctf_*, op4cp_park) run Capture the Flag.

MAP="${OPFOR_MAP:-op4_bootcamp}"
CYCLE=/game/gearbox_downloads/bipops_mapcycle.txt

# The game's first map change always loads the first map of the rotation, so a
# server started on that map would play it twice. Start the rotation file after
# the starting map instead (the file is rendered again on every start).
if [ -f "$CYCLE" ]; then
  mapfile -t maps < <(tr -d '\r' <"$CYCLE" | sed '/^[[:space:]]*$/d')
  for i in "${!maps[@]}"; do
    if [ "${maps[$i]}" == "$MAP" ] && [ "${#maps[@]}" -gt 1 ]; then
      printf '%s\n' "${maps[@]:$((i + 1))}" "${maps[@]:0:$((i + 1))}" | sed '/^$/d' >"$CYCLE"
      break
    fi
  done
fi

exec /gameservers/_hlds/hlds-start.sh gearbox \
  "${OPFOR_PORT:-27015}" "$MAP" "${OPFOR_MAXPLAYERS:-16}"
