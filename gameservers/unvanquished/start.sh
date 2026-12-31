#!/bin/bash
set -e

# Unvanquished dedicated server launch script.
#
# install.sh puts the official release's Linux server (daemonded, the NaCl loader that runs the
# game logic in its sandbox, and the game packages) in /game/unvanquished, replaced as a whole
# on an update. Only eight of the eleven stock maps are installed (see install.sh); start.sh
# refuses to start when any other map package is found where the engine looks for packages.
#
# Everything the server writes lives in its home dir /game/unvanquished-data (-homepath), the
# backupdir:
#   game/games.log, game/stats/     match log and per-match gameplay stats
#   game/admin.dat                  bans and registered names, written by the game when they
#                                   change (no admins are set up by BipOps)
#   game/maps/*.navMesh             bot navigation meshes made per map (a cache, not backed up)
#   config/server.cfg               written at every start from the settings (not backed up:
#                                   it holds the join password)
#   config/map/*.cfg                the map rotation, written at every start (g_nextMap per
#                                   map, see unvanquished-config.py)
#
# Stop: the engine shuts the match down and exits on SIGTERM ("Quitting", "ShutdownGame") in
# well under a second, also when the sandboxed game logic gets the TERM at the same time.
# Ready and players: the manager asks the server for its info over UDP ("getinfo", what the
# server browser sends) until it answers with a map loaded, then prints
# "[bipops] Unvanquished server ready". It asks again every 30 s and prints
# "[bipops] Players online: N" (connected players; the engine counts bots separately). Server
# output that starts with "[bipops" is indented by unvanquished-filter.pl, so no player can
# fake those lines.

GAME=/game/unvanquished
DATA=/game/unvanquished-data
DIR=/gameservers/unvanquished
RUN=/tmp/unvanquished-run
MAPS="antares forlorn parpax plat23 spacetracks station15 thunder vega"

log() { echo "[bipops] $*"; }

cd /game

# --- Install check (update-game ignores install.sh's exit status) ----------------------
VERSION=""
[ -x "$GAME/daemonded" ] && [ -f "$GAME/.bipops-version" ] && VERSION=$(tr -dc '0-9.' <"$GAME/.bipops-version")
if [ -z "$VERSION" ]; then
  log "ERROR: Unvanquished is not installed in $GAME (see the install log above)."
  exit 1
fi

# --- Only the offered maps ----------------------------------------------------------------
# The engine loads packages from $GAME/pkg and $DATA/pkg. Nothing belongs in $DATA/pkg (the
# server downloads nothing), so it is emptied; $GAME/pkg must hold exactly the offered maps.
mkdir -p "$DATA/config" "$DATA/game"
chmod 700 "$DATA"
rm -rf "$DATA/pkg"
mkdir -p "$DATA/pkg"
FOUND=$(cd "$GAME/pkg" && ls | grep -i '^map-' | sed 's/^map-\(.*\)_[^_]*\.dpk$/\1/' | sort | tr '\n' ' ')
WANT=$(printf '%s\n' $MAPS | sort | tr '\n' ' ')
if [ "$FOUND" != "$WANT" ] || ls "$GAME/pkg" | grep -qiv '\.dpk$'; then
  log "ERROR: $GAME/pkg does not hold exactly the offered maps ($WANT); found: $FOUND. Not starting."
  exit 1
fi
rm -rf "$RUN" "$DATA/lock-server" "$DATA"/*.nacl_loader.log "$DATA/crashdump"
mkdir -p "$RUN"
chmod 700 "$RUN"

# --- Settings -----------------------------------------------------------------------------
python3 -I "$DIR/unvanquished-config.py" "$DATA" "$RUN/args"
mapfile -t ARGS <"$RUN/args"
PORT="${UNVANQUISHED_PORT:-27960}"
[[ "$PORT" =~ ^[0-9]{1,5}$ ]] && [ "$PORT" -ge 1 ] && [ "$PORT" -le 65535 ] || PORT=27960
log "Unvanquished $VERSION (maps: $MAPS)"

SERVER_PID=""
MANAGER_PID=""

# Manager: refuses a moved port, prints the ready line once the server answers an info request
# with a map loaded, then every 30 s the player count (on change and every 10 minutes).
manager() {
  trap 'exit 0' TERM INT
  local info n last=-1 polls=0 opened
  until [ -s "$RUN/port" ]; do
    kill -0 "$SERVER_PID" 2>/dev/null || exit 0
    sleep 1
  done
  opened=$(tr -dc '0-9' <"$RUN/port")
  if [ "$opened" != "$PORT" ]; then
    log "ERROR: UDP port $PORT is taken, and the engine opened port $opened instead. Stopping the server."
    kill -TERM "$SERVER_PID" 2>/dev/null
    exit 0
  fi
  until info=$(python3 -I "$DIR/unvanquished-info.py" 127.0.0.1 "$PORT"); do
    kill -0 "$SERVER_PID" 2>/dev/null || exit 0
    sleep 2
  done
  log "Unvanquished server ready: ${info#* map=}, players can join on UDP port $PORT"
  while true; do
    if info=$(python3 -I "$DIR/unvanquished-info.py" 127.0.0.1 "$PORT"); then
      n="${info#players=}"
      n="${n%% *}"
      if [ "$n" != "$last" ] || [ $((polls % 20)) -eq 0 ]; then
        log "Players online: $n"
      fi
      last="$n"
      polls=$((polls + 1))
    fi
    sleep 30 &
    wait $! || true
  done
}

stop_server() {
  trap '' TERM INT
  log "Stop requested."
  [ -n "$MANAGER_PID" ] && kill -TERM "$MANAGER_PID" 2>/dev/null || true
  if [ -n "$SERVER_PID" ] && kill -0 "$SERVER_PID" 2>/dev/null; then
    kill -TERM "$SERVER_PID" 2>/dev/null || true
    for _ in $(seq 1 80); do
      kill -0 "$SERVER_PID" 2>/dev/null || break
      sleep 0.1
    done
    if kill -0 "$SERVER_PID" 2>/dev/null; then
      log "WARNING: the server did not quit within 8 s; killing it."
      kill -KILL "$SERVER_PID" 2>/dev/null || true
    fi
    wait "$SERVER_PID" 2>/dev/null || true
  fi
  [ -n "$MANAGER_PID" ] && wait "$MANAGER_PID" 2>/dev/null || true
  log "Unvanquished stopped."
  exit 0
}
trap stop_server TERM INT

ulimit -c 0
cd "$GAME"
export UNVANQUISHED_PASSWORD
# -noforward: never hand the command line to another running instance. -nocrashhandler: no
# crash_server helper (not installed). The server console is not used (stdin is /dev/null).
/gameservers/_shared/run-masked.sh UNVANQUISHED_PASSWORD -- \
  ./daemonded -noforward -nocrashhandler -homepath "$DATA" "${ARGS[@]}" \
  +exec server.cfg </dev/null > >(exec perl "$DIR/unvanquished-filter.pl" "$RUN/port") 2>&1 &
SERVER_PID=$!
manager &
MANAGER_PID=$!

set +e
wait "$SERVER_PID"
STATUS=$?
while kill -0 "$SERVER_PID" 2>/dev/null; do
  wait "$SERVER_PID"
  STATUS=$?
done
kill -TERM "$MANAGER_PID" 2>/dev/null
wait "$MANAGER_PID" 2>/dev/null
if [ -s "$RUN/port" ] && [ "$(tr -dc '0-9' <"$RUN/port")" != "$PORT" ]; then
  STATUS=1
fi
log "Unvanquished exited on its own (code $STATUS)."
exit "$STATUS"
