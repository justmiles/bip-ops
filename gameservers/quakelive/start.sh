#!/bin/bash
set -e

# Quake Live dedicated server (native 64-bit Linux, Steam app 349090).
# Settings: /game/quakelive/baseq3/server.cfg, rendered from QUAKELIVE_* by
# configure-game. /game/quakelive is fs_homepath, so game updates never touch it.
# Passwords stay in server.cfg, never on the command line or in the log.
#
# The server reads console commands from stdin. start.sh feeds it from a private
# FIFO so a stop can send "quit": the game then writes its access list (bans and
# moderators made in the game) before it exits.

cd /game

PORT="${QUAKELIVE_PORT:-27960}"
HOMEPATH=/game/quakelive
BASE="$HOMEPATH/baseq3"
ACCESS="$BASE/access.txt"
POOLFILE="$BASE/bipops_mappool.txt"
ADMINS_ADDED="$BASE/.bipops-admins"
WORKSHOP_DIR=/game/steamapps/workshop/content/282440
mkdir -p "$BASE"

# A crash must not dump a core on the Nomad host (core_pattern pipes to systemd-coredump).
ulimit -c 0

if [ ! -x /game/qzeroded.x64 ] || [ ! -s /game/baseq3/pak00.pk3 ]; then
  echo "ERROR: Quake Live install is incomplete (qzeroded.x64 or baseq3/pak00.pk3 missing). Not starting."
  exit 1
fi

# Admin-editable commands, run by the game after server.cfg and kept in backups.
[ -f "$BASE/autoexec.cfg" ] ||
  printf '// Your own server commands. Runs after the BipOps settings (server.cfg).\n' >"$BASE/autoexec.cfg"

# --- Game mode and map pool -------------------------------------------------
GAMETYPE=$(echo "${QUAKELIVE_GAMETYPE:-ffa}" | tr '[:upper:]' '[:lower:]' | tr -d '[:space:]')
case "$GAMETYPE" in
  ffa | duel | tdm | ca | ctf | ft | dom | race) POOLMODE="$GAMETYPE" ;;
  iffa) POOLMODE=ffa ;;
  ictf) POOLMODE=ctf ;;
  ift) POOLMODE=ft ;;
  *)
    echo "Unknown game mode '$GAMETYPE'; using ffa"
    GAMETYPE=ffa POOLMODE=ffa
    ;;
esac

# Every map the server can load: stock maps plus any .pk3 in the homepath and
# downloaded Workshop items.
known_maps() {
  local f
  for f in /game/baseq3/*.pk3 "$BASE"/*.pk3 "$WORKSHOP_DIR"/*/*.pk3; do
    [ -f "$f" ] && unzip -Z1 "$f" 'maps/*.bsp' 2>/dev/null
  done | sed -n -E 's#^maps/([^/]+)\.bsp$#\1#p' | tr '[:upper:]' '[:lower:]' | sort -u
}
KNOWN=$(known_maps)
is_known() { grep -qx "$1" <<<"$KNOWN"; }

# The stock pool for the mode, from the files that ship with the server.
stock_pool() {
  local f="/game/baseq3/mappool_$POOLMODE.txt"
  [ -f "$f" ] || f=/game/baseq3/mappool.txt
  tr -d '\r' <"$f" | sed -n -E "s/^([a-z0-9_]+)\\|${POOLMODE}[[:space:]]*\$/\\1/p"
}

WORKSHOP_IDS=$(grep -cE '^[0-9]+$' "$BASE/workshop.txt" 2>/dev/null || true)
POOL=()
if [ -n "${QUAKELIVE_MAPPOOL// /}" ]; then
  IFS=',' read -r -a wanted <<<"$QUAKELIVE_MAPPOOL"
  for m in "${wanted[@]}"; do
    m=$(echo "$m" | tr '[:upper:]' '[:lower:]' | tr -d '[:space:]')
    [ -n "$m" ] || continue
    # Workshop maps arrive only once the server is running, so with Workshop items
    # set an unknown map is kept (it may come from them).
    if is_known "$m" || [ "${WORKSHOP_IDS:-0}" -gt 0 ]; then
      POOL+=("$m")
    else
      echo "Map '$m' is not installed; leaving it out of the map pool"
    fi
  done
fi
if [ "${#POOL[@]}" -eq 0 ]; then
  mapfile -t POOL < <(stock_pool)
fi
printf '%s\n' "${POOL[@]/%/|$GAMETYPE}" >"$POOLFILE"

MAP=$(echo "${QUAKELIVE_MAP:-}" | tr '[:upper:]' '[:lower:]' | tr -d '[:space:]')
if [ -n "$MAP" ] && ! is_known "$MAP" && [ "${WORKSHOP_IDS:-0}" -eq 0 ]; then
  echo "Map '$MAP' is not installed; starting on a random map from the pool"
  MAP=""
fi
if [ -n "$MAP" ]; then
  STARTUP="map $MAP $GAMETYPE"
else
  STARTUP="startRandomMap"
fi

# --- Admins -------------------------------------------------------------------
# The game rewrites access.txt before each map load and at exit, keeping every
# entry it loaded. Add the configured admins and remove only admins that BipOps
# added on an earlier start and that are no longer configured, so bans and
# moderators made in the game stay.
[ -f "$ACCESS" ] || printf '# 1 entry per line, format: steamid|(mod|admin|ban)\n' >"$ACCESS"
# The game writes the file with CRLF line ends.
sed -i 's/\r$//' "$ACCESS"
mapfile -t WANT < <(echo "${QUAKELIVE_ADMINS:-}" | tr ';' ',' | tr ',' '\n' | tr -d '[:space:]' | grep -E '^[0-9]{17}$' | sort -u)
if [ -f "$ADMINS_ADDED" ]; then
  while read -r id; do
    [ -n "$id" ] || continue
    if ! printf '%s\n' "${WANT[@]}" | grep -qx "$id"; then
      sed -i "/^$id|admin\$/d" "$ACCESS"
    fi
  done <"$ADMINS_ADDED"
fi
for id in "${WANT[@]}"; do
  sed -i "/^$id|/d" "$ACCESS"
  echo "$id|admin" >>"$ACCESS"
done
printf '%s\n' "${WANT[@]}" | sed '/^$/d' >"$ADMINS_ADDED"

if ! [[ "$PORT" =~ ^[0-9]+$ ]]; then PORT=27960; fi
MAXPLAYERS="${QUAKELIVE_MAXPLAYERS:-16}"
if ! [[ "$MAXPLAYERS" =~ ^[0-9]+$ ]] || [ "$MAXPLAYERS" -lt 2 ]; then
  MAXPLAYERS=16
elif [ "$MAXPLAYERS" -gt 32 ]; then
  echo "Max players $MAXPLAYERS is above 32; using 32"
  MAXPLAYERS=32
fi

echo "Starting Quake Live: port=$PORT mode=$GAMETYPE start=\"$STARTUP\" pool=${#POOL[@]} maps maxplayers=$MAXPLAYERS admins=${#WANT[@]}"

# --- Launch -------------------------------------------------------------------
CONSOLE="$HOME/.quakelive-console"
rm -f "$CONSOLE"
mkfifo -m 600 "$CONSOLE"
exec 3<>"$CONSOLE"

# The game ignores TERM, HUP and INT (inherited), so a container stop reaches it
# only as the "quit" below. stdbuf: the console output is block-buffered on a pipe.
# A console query of a password cvar would print it: sed masks those replies.
(
  trap '' TERM HUP INT
  export LD_LIBRARY_PATH="/game/linux64:${LD_LIBRARY_PATH}"
  exec stdbuf -oL -eL ./qzeroded.x64 +set net_strict 1 +set net_port "$PORT" \
    +set fs_homepath "$HOMEPATH" +set sv_maxClients "$MAXPLAYERS" \
    +set serverstartup "$STARTUP" <&3 \
    > >(trap '' TERM HUP INT; exec sed -u -E 's/"(g_password|sv_privatePassword|zmq_rcon_password|zmq_stats_password)" is:"[^"]*"/"\1" is:"***"/I') 2>&1
) &
GAME=$!

stop() {
  # No set -e here: s6 also TERMs this script's own sleep during a stop.
  set +e
  trap '' TERM INT HUP
  echo "Stopping Quake Live"
  echo quit >&3 || true
  for _ in $(seq 1 20); do
    kill -0 "$GAME" 2>/dev/null || break
    sleep 0.25
  done
  kill -KILL "$GAME" 2>/dev/null || true
  wait "$GAME" 2>/dev/null || true
  exit 0
}
trap stop TERM INT HUP

rc=0
wait "$GAME" || rc=$?
exit "$rc"
