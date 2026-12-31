#!/bin/bash
set -e

# Hurry Curry! dedicated server launch script.
#
# The server (AGPL-3.0-only, Rust) and its game data (maps, recipes) are built into the image
# from the tagged upstream source (Dockerfile stage hurrycurry-builder, /opt/hurrycurry), so
# there is nothing to download at start. Built without the mDNS, UPnP and public registry
# features: the server never announces itself, and players join by address.
#
# What is kept lives in /game/hurrycurry-data (XDG_DATA_HOME of the server), the backupdir:
#   hurrycurry/scoreboards.json   the best scores per map, written (temp file + rename) when a
#                                 game ends. A game being played lives only in memory: a stop
#                                 ends it, and its score is not recorded.
#
# Settings are command-line arguments (the server reads no config file): an argument array, so
# no value can add another option. Values have control characters removed and are cut to a
# length.
#
# Ready and players: the manager connects to the game port with hurrycurry-info.py (the
# WebSocket handshake and the packets the game client reads before it joins) until the server
# answers, then prints "[bipops] Hurry Curry! server ready". Every 30 s it prints
# "[bipops] Players online: N" (people: players of class chef plus spectators, the connections
# without a player; bots and customers are not counted) on a change and every 10 minutes. The log filter (hurrycurry-log.awk) indents server
# output lines that start with "[bipops", so no server line can fake them, and drops the lines of
# the probe's own connection.
#
# The server exits only on a fatal error (it stops accepting connections when accept() fails);
# this script starts it again within 2 s and gives up after 5 exits within 10 minutes.
#
# Stop: the server has no signal handler and exits at once on SIGTERM. Nothing is lost that
# was saved: scoreboards.json is only written at the end of a game, atomically.

DIR=/gameservers/hurrycurry
SERVER=/opt/hurrycurry/bin/hurrycurry-server
GAMEDATA=/opt/hurrycurry/data
DATA=/game/hurrycurry-data
log() { echo "[bipops] $*"; }

if [ ! -x "$SERVER" ] || [ ! -f "$GAMEDATA/index.yaml" ]; then
  log "ERROR: the Hurry Curry! server is not in this image ($SERVER)."
  exit 1
fi

# Text setting: control characters removed, cut to $2 characters.
clean() { printf '%s' "$1" | tr -d '\000-\037\177' | cut -c "1-$2"; }

PORT="${HURRYCURRY_PORT:-27032}"
[[ "$PORT" =~ ^[0-9]{1,5}$ ]] && [ "$PORT" -ge 1 ] && [ "$PORT" -le 65535 ] || PORT=27032

NAME=$(clean "${HURRYCURRY_SERVER_NAME:-}" 64)
[ -n "${NAME//[[:space:]]/}" ] || NAME="A BipOps Hurry Curry! Server"
MOTD=$(clean "${HURRYCURRY_MOTD:-}" 256)
# The server carries a BipOps change (server.patch), so AGPL-3.0 section 13 asks us to offer
# its source to the players: the lobby's screen shows the message of the day.
SOURCE="Server source (AGPL-3.0, Hurry Curry! 3.1.2 with a BipOps change): https://github.com/justmiles/bip-ops/tree/main/gameservers/hurrycurry"

ARGS=(--data-dir "$GAMEDATA" --listen "0.0.0.0:$PORT" --server-name "$NAME")
if [ -n "${MOTD//[[:space:]]/}" ]; then
  ARGS+=(--motd "$MOTD

$SOURCE")
else
  ARGS+=(--motd "$SOURCE")
fi
case "${HURRYCURRY_SKIP_VOTING:-false}" in
  [Tt]rue | 1 | [Yy]es) ARGS+=(--skip-voting) ; VOTING="off (every start/end request is carried out at once)" ;;
  *) VOTING="on" ;;
esac

mkdir -p "$DATA"
VERSION=$("$SERVER" --version 2>/dev/null | head -n 1 | tr -dc '0-9A-Za-z.() -' | head -c 64)
log "Hurry Curry! server $VERSION, TCP port $PORT (WebSocket), voting $VOTING; not on the public server list, players join by address"

ulimit -c 0

SERVER_PID=""
MANAGER_PID=""
STOPPING=0

manager() {
  trap 'exit 0' TERM INT
  local info n major last=-1 polls=0 ready=0
  while true; do
    if info=$(python3 -I "$DIR/hurrycurry-info.py" 127.0.0.1 "$PORT"); then
      n="${info#people=}"
      n="${n%% *}"
      if [ "$ready" = 0 ]; then
        major="${info#* major=}"
        log "Hurry Curry! server ready: players can join on TCP port $PORT (protocol ${major%% *})"
        ready=1
      fi
      if [ "$n" != "$last" ] || [ $((polls % 20)) -eq 0 ]; then
        log "Players online: $n"
      fi
      last="$n"
      polls=$((polls + 1))
    elif [ "$ready" = 1 ]; then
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
    for _ in $(seq 1 50); do
      kill -0 "$SERVER_PID" 2>/dev/null || break
      sleep 0.1
    done
    kill -KILL "$SERVER_PID" 2>/dev/null || true
    wait "$SERVER_PID" 2>/dev/null || true
  fi
  [ -n "$MANAGER_PID" ] && wait "$MANAGER_PID" 2>/dev/null || true
  log "Hurry Curry! stopped."
  exit 0
}
trap stop_server TERM INT

manager &
MANAGER_PID=$!

cd /game
set +e
EXITS=()
while true; do
  # A clean environment: only what the server needs. The log filter (hurrycurry-log.awk)
  # ignores TERM (a stop signals every process of bipops) and ends when the server closes its
  # output, so its last lines are still logged.
  env -i HOME=/home/bipops USER=bipops PATH=/usr/local/bin:/usr/bin:/bin LANG=C.UTF-8 \
    XDG_DATA_HOME="$DATA" LOG=info \
    "$SERVER" "${ARGS[@]}" \
    > >(trap '' TERM INT; exec mawk -W interactive -f "$DIR/hurrycurry-log.awk") 2>&1 &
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
  log "The server exited (code $STATUS); starting it again in 2 s. The game being played has ended."
  sleep 2 &
  wait $!
  [ "$STOPPING" = 1 ] && break
done
wait "$MANAGER_PID" 2>/dev/null
exit 0
