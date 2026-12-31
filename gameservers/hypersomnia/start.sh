#!/bin/bash
set -e

# Hypersomnia dedicated server launch script.
#
# install.sh puts the newest signed headless build in /game/hypersomnia (the unpacked AppImage),
# replaced as a whole on an update. Everything kept lives in the server's app data dir
# /game/hypersomnia-data (--appdata-dir), the backupdir:
#   user/.keys/server.key    the server's identity key, made on the first start (players' games
#                            know the server by it; keep it secret)
#   user/runtime_prefs.json  what the administration panel changed (map, game mode, map cycle),
#                            cut down at every start by hypersomnia-config.py
#   user/server_bans.json    the bans
#   user/conf.d/             bipops.json and private.json, rewritten at every start from the
#                            settings (not backed up: private.json holds the password)
#   logs/, cache/            the game's own logs and caches (not backed up)
#
# A match lives only in the server's memory: a stop or restart ends the round being played. The
# server goes on from the map it was on.
#
# Settings: hypersomnia-config.py writes them as JSON files; the game is started with every
# HYPERSOMNIA_* variable removed from its environment, so only those files configure it.
#
# Ready and players: the manager asks the server for its heartbeat over the game port
# (hypersomnia-info.py, the request the game sends for a favorite server; signed by the server's
# key) until it answers, then prints "[bipops] Hypersomnia server ready". Every 30 s it prints
# "[bipops] Players online: N" (human players and spectators; bots are not counted) on a change
# and every 10 minutes. Server output lines that start with "[bipops" are indented by one space,
# so no server line can fake them.
#
# The server exits on an admin's Restart or Shutdown in the administration panel (and on a
# crash); this script starts it again within 2 s, so the platform does not see a stop. It gives up
# after 5 exits within 10 minutes.
#
# Stop: the server exits about 1 s after SIGTERM ("Gracefully shutting down"), writing
# runtime_prefs.json on the way out.

DIR=/gameservers/hypersomnia
GAME=/game/hypersomnia
DATA=/game/hypersomnia-data
USERDIR="$DATA/user"
log() { echo "[bipops] $*"; }

cd /game

# --- Install check (update-game ignores install.sh's exit status) ----------------------
VERSION=""
[ -x "$GAME/usr/bin/Hypersomnia" ] && [ -f "$GAME/.bipops-version" ] &&
  VERSION=$(head -n 1 "$GAME/.bipops-version" | tr -dc '0-9.')
if [ -z "$VERSION" ]; then
  log "ERROR: Hypersomnia is not installed in $GAME (see the install log above)."
  exit 1
fi

PORT="${HYPERSOMNIA_PORT:-8412}"
[[ "$PORT" =~ ^[0-9]{1,5}$ ]] && [ "$PORT" -ge 1 ] && [ "$PORT" -le 65535 ] || PORT=8412

umask 077
mkdir -p "$USERDIR/conf.d"
chmod 700 "$DATA" "$USERDIR"
python3 -I "$DIR/hypersomnia-config.py" write "$USERDIR" "$PORT"
log "Hypersomnia $VERSION, UDP port $PORT (not on the public server list; players join by address)"

ulimit -c 0

SERVER_PID=""
MANAGER_PID=""
STOPPING=0

# Manager: ready line once the server answers its heartbeat request, then every 30 s the
# player count (printed on a change and every 10 minutes).
manager() {
  trap 'exit 0' TERM INT
  local info n last=-1 polls=0 ready=0
  while true; do
    if info=$(python3 -I "$DIR/hypersomnia-info.py" 127.0.0.1 "$PORT"); then
      if [ "$ready" = 0 ]; then
        log "Hypersomnia server ready: players can join on UDP port $PORT (${info##* })"
        ready=1
      fi
      n="${info#humans=}"
      n="${n%% *}"
      if [ "$n" != "$last" ] || [ $((polls % 20)) -eq 0 ]; then
        log "Players online: $n"
      fi
      last="$n"
      polls=$((polls + 1))
    elif [ "$ready" = 1 ] && [ "$last" != -1 ]; then
      # No answer (a relaunch in progress): report again once it answers.
      last=-1
      ready=0
    fi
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
    kill -KILL "$SERVER_PID" 2>/dev/null || true
    wait "$SERVER_PID" 2>/dev/null || true
  fi
  [ -n "$MANAGER_PID" ] && wait "$MANAGER_PID" 2>/dev/null || true
  log "Hypersomnia stopped."
  exit 0
}
trap stop_server TERM INT

manager &
MANAGER_PID=$!

cd "$GAME/usr/share/hypersomnia"
set +e
EXITS=()
while true; do
  # A clean environment: no HYPERSOMNIA_* variable reaches the game. The log filter ignores TERM
  # (a stop signals every process of bipops) and ends when the game closes its output, so the
  # game's shutdown lines are still logged.
  env -i HOME=/home/bipops USER=bipops PATH=/usr/local/bin:/usr/bin:/bin LANG=C.UTF-8 \
    ../../bin/Hypersomnia --appdata-dir "$DATA" --no-update-on-launch \
    > >(trap '' TERM INT; exec sed -u 's/^\[bipops/ [bipops/') 2>&1 &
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
  log "The server exited (code $STATUS); starting it again in 2 s. The round being played has ended."
  sleep 2 &
  wait $!
  [ "$STOPPING" = 1 ] && break
  python3 -I "$DIR/hypersomnia-config.py" write "$USERDIR" "$PORT"
done
wait "$MANAGER_PID" 2>/dev/null
exit 0
