#!/bin/bash
set -e

# TES3MP (Morrowind multiplayer) dedicated server launch script.
#
# install.sh puts the server (release 0.8.1) in /game/tes3mp, replaced as a whole on an update.
# The world is the CoreScripts data folder, /game/tes3mp-data/data (the backupdir): players,
# cells, world, record stores and map tiles as JSON, plus the ban list. An update never
# touches it. Everything else is rebuilt at every start in /tmp/tes3mp (inside the container,
# not backed up, mode 700):
#   home/.config/openmw/tes3mp-server.cfg   the server's settings, with the join password
#   home/.config/openmw/*.log               the server's own log copy
#   server/scripts                          CoreScripts from the install, plus scripts/bipops.lua
#   server/lib, server/data                 links to the install's Lua libraries and the world
#   bipops-settings.json                    script settings for bipops.lua (JSON, never Lua)
#   status.json                             player count written by bipops.lua every 5 s
#
# No Morrowind file is on the server. Players bring their own copy of Morrowind and the free
# TES3MP 0.8.1 client.
#
# Ready and players: once the scripts have started (status.json) and the UDP port is bound,
# this prints "[bipops] TES3MP server ready". Every 30 s it prints "[bipops] Players online: N"
# on a change and every 10 minutes: players that passed the join checks, logged in or still at
# the login dialog. Server lines that start with "[bipops" are indented (tes3mp-config.py
# filter), and the password of a refused join is hidden.
#
# Stop: on SIGTERM the server calls OnServerExit, where bipops.lua writes every logged-in
# player, loaded cell, record store and the world to disk, then it exits ("Quitting
# peacefully."). CoreScripts also saves most changes as they happen.
# If the server exits on its own (a script error stops it) it is started again within 5 s; this
# gives up after 5 exits within 10 minutes.

DIR=/gameservers/tes3mp
GAME=/game/tes3mp
DATA=/game/tes3mp-data
RUN=/tmp/tes3mp
log() { echo "[bipops] $*"; }

cd /game

# --- Install check (update-game ignores install.sh's exit status) ----------------------
VERSION=""
[ -x "$GAME/tes3mp-server.x86_64" ] && [ -f "$GAME/server/scripts/serverCore.lua" ] &&
  [ -f "$GAME/.bipops-version" ] && VERSION=$(tr -dc '0-9.' <"$GAME/.bipops-version")
if [ -z "$VERSION" ]; then
  log "ERROR: TES3MP is not installed in $GAME (see the install log above)."
  exit 1
fi

PORT="${TES3MP_PORT:-25565}"
[[ "$PORT" =~ ^[0-9]{1,5}$ ]] && [ "$PORT" -ge 1 ] && [ "$PORT" -le 65535 ] || PORT=25565
export TES3MP_PORT="$PORT"

# --- World folder (kept) ----------------------------------------------------------------
umask 077
mkdir -p "$DATA"
chmod 700 "$DATA"
if [ ! -d "$DATA/data" ]; then
  cp -a "$GAME/server/data" "$DATA/data.new"
  mv "$DATA/data.new" "$DATA/data"
  log "New world folder created in $DATA/data."
fi
for d in player cell world recordstore map custom; do
  mkdir -p "$DATA/data/$d"
done
[ -f "$DATA/data/banlist.json" ] || cp "$GAME/server/data/banlist.json" "$DATA/data/banlist.json"
# The data files players must have: the stock list (Morrowind, Tribunal and Bloodmoon,
# English or Russian edition), restored at every start.
cp "$GAME/server/data/requiredDataFiles.json" "$DATA/data/requiredDataFiles.json"

# --- Run folder (rebuilt) ---------------------------------------------------------------
rm -rf "$RUN"
mkdir -p "$RUN/home/.config/openmw" "$RUN/server"
cp -a "$GAME/server/scripts" "$RUN/server/scripts"
cp "$DIR/scripts/bipops.lua" "$RUN/server/scripts/custom/bipops.lua"
printf -- '-- Written by BipOps start.sh at every start. Custom scripts are not offered.\nrequire("custom/bipops")\n' \
  >"$RUN/server/scripts/customScripts.lua"
ln -s "$GAME/server/lib" "$RUN/server/lib"
ln -s "$DATA/data" "$RUN/server/data"
export HOME="$RUN/home"
SUMMARY=$(python3 -I "$DIR/tes3mp-config.py" settings "$RUN" "$HOME/.config/openmw")
log "TES3MP $VERSION (OpenMW 0.47), UDP port $PORT: $SUMMARY"

ulimit -c 0
PORT_HEX=$(printf ':%04X ' "$PORT")

SERVER_PID=""
MANAGER_PID=""
STOPPING=0

players_now() {
  # Prints the count from status.json when bipops.lua wrote it in the last 60 s.
  [ -f "$RUN/status.json" ] || return 1
  local age
  age=$(($(date +%s) - $(stat -c %Y "$RUN/status.json")))
  [ "$age" -le 60 ] || return 1
  tr -d '\n' <"$RUN/status.json" | sed -n 's/.*"players":\([0-9]\{1,4\}\)[,}].*/\1/p'
}

port_bound() {
  grep -q "$PORT_HEX" /proc/net/udp /proc/net/udp6 2>/dev/null
}

# Manager: ready line once the scripts run and the port is bound, then every 30 s the player
# count (on a change and every 10 minutes).
manager() {
  trap 'exit 0' TERM INT
  local n last=-1 polls=0 ready=0
  while true; do
    if n=$(players_now) && [ -n "$n" ] && port_bound; then
      if [ "$ready" = 0 ]; then
        log "TES3MP server ready: players can join on UDP port $PORT"
        ready=1
      fi
      if [ "$n" != "$last" ] || [ $((polls % 20)) -eq 0 ]; then
        log "Players online: $n"
      fi
      last="$n"
      polls=$((polls + 1))
    fi
    # Keep the server's own log copy (it also holds chat) from growing without end.
    find "$HOME/.config/openmw" -maxdepth 1 -name 'tes3mp-server-*.log' -size +64M -exec truncate -s 0 {} + 2>/dev/null || true
    if [ "$ready" = 0 ]; then
      sleep 2 &
    else
      sleep 30 &
    fi
    wait $! || true
  done
}

stop_server() {
  trap '' TERM INT
  STOPPING=1
  log "Stop requested."
  [ -n "$MANAGER_PID" ] && kill -TERM "$MANAGER_PID" 2>/dev/null || true
  if [ -n "$SERVER_PID" ] && kill -0 "$SERVER_PID" 2>/dev/null; then
    kill -TERM "$SERVER_PID" 2>/dev/null || true
    for _ in $(seq 1 80); do
      kill -0 "$SERVER_PID" 2>/dev/null || break
      sleep 0.1
    done
    if kill -0 "$SERVER_PID" 2>/dev/null; then
      log "WARNING: the server did not exit within 8 s; killing it."
      kill -KILL "$SERVER_PID" 2>/dev/null || true
    fi
    wait "$SERVER_PID" 2>/dev/null || true
  fi
  [ -n "$MANAGER_PID" ] && wait "$MANAGER_PID" 2>/dev/null || true
  log "TES3MP stopped."
  exit 0
}
trap stop_server TERM INT

manager &
MANAGER_PID=$!

cd "$GAME"
set +e
EXITS=()
while true; do
  rm -f "$RUN/status.json"
  LD_LIBRARY_PATH="$GAME/lib" ./tes3mp-server.x86_64 \
    > >(exec python3 -I "$DIR/tes3mp-config.py" filter) 2>&1 &
  SERVER_PID=$!
  wait "$SERVER_PID"
  STATUS=$?
  while kill -0 "$SERVER_PID" 2>/dev/null; do
    wait "$SERVER_PID"
    STATUS=$?
  done
  [ "$STOPPING" = 1 ] && break
  NOW=$(date +%s)
  RECENT=()
  for t in "${EXITS[@]}"; do
    [ $((NOW - t)) -lt 600 ] && RECENT+=("$t")
  done
  RECENT+=("$NOW")
  EXITS=("${RECENT[@]}")
  if [ "${#EXITS[@]}" -ge 5 ]; then
    log "ERROR: the server exited 5 times within 10 minutes (last code $STATUS); giving up."
    kill -TERM "$MANAGER_PID" 2>/dev/null
    wait "$MANAGER_PID" 2>/dev/null
    exit 1
  fi
  log "The server exited (code $STATUS); starting it again in 5 s."
  sleep 5 &
  wait $!
  [ "$STOPPING" = 1 ] && break
done
wait "$MANAGER_PID" 2>/dev/null
exit 0
