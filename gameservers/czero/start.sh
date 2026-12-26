#!/bin/bash
set -e

# Counter-Strike: Condition Zero dedicated server (HLDS, GoldSrc, native 32-bit Linux).
# Settings come from czero_downloads/bipops.cfg (CZERO_* env vars, rendered by
# configure-game); passwords are never on the command line.
#
# The bots need a navigation file per map. Every stock map ships one. On a custom
# map without one, the first bot builds it (seconds to minutes at a full core,
# "Connecting navigation areas..." in the log), saves czero/maps/<map>.nav, and the
# game library then quits the dedicated server. Relaunch on that map once, so the
# server comes straight back with bots instead of stopping.
PORT="${CZERO_PORT:-27015}"
MAP="${CZERO_MAP:-de_dust2_cz}"
MAXPLAYERS="${CZERO_MAXPLAYERS:-16}"
MARK="$HOME/.czero-launch"

while true; do
  touch "$MARK"
  rc=0
  /gameservers/_hlds/hlds-start.sh czero "$PORT" "$MAP" "$MAXPLAYERS" || rc=$?
  # A stop (TERM, INT or KILL) is never relaunched. The quit after a navigation
  # build ends in a segfault in the Steam shutdown (exit 139), so that one is.
  case "$rc" in 130 | 137 | 143) exit "$rc" ;; esac
  NAV=$(find /game/czero/maps /game/czero_downloads/maps -maxdepth 1 -name '*.nav' \
    -newer "$MARK" -printf '%f\n' 2>/dev/null | head -n1)
  [ -n "$NAV" ] || exit "$rc"
  MAP="${NAV%.nav}"
  echo "Built bot navigation for $MAP; the game quits after that. Relaunching on $MAP"
done
