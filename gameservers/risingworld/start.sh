#!/bin/bash
set -e

# Rising World (Unity) dedicated server launch script (native Linux, headless).
# Ports: RISINGWORLD_GAME_PORT (UDP, default 4255) and, fixed by the game,
# RISINGWORLD_GAME_PORT - 1 (TCP: HTTP query webserver used by the server list
# and svc-metrics; UDP: Steam).
#
# Settings: the server writes /game/server.properties from its own example on
# first start. The variables below are passed as "+Key=value" launch overrides
# on every start, so they always win; any other key can be edited in
# server.properties and is kept.
#
# Saving: the world is SQLite (WAL) in /game/Worlds/<world name>/ and changes
# are written as they happen. On SIGTERM the server shuts down cleanly ("Close
# SQLite databases") and checkpoints the WAL, so no console command is needed.

cd /game

GAME_PORT="${RISINGWORLD_GAME_PORT:-4255}"
QUERY_PORT=$((GAME_PORT - 1))

ARGS=(
  "+Server_Name=${RISINGWORLD_SERVER_NAME:-BipOps Rising World Server}"
  "+Server_Password=${RISINGWORLD_PASSWORD:-}"
  "+Server_Port=${GAME_PORT}"
  "+Server_Visible=${RISINGWORLD_SERVER_VISIBLE:-True}"
  "+Server_Admins=${RISINGWORLD_ADMINS:-}"
  "+Server_WebserverEnabled=True"
  "+Server_ClearConsole=False"
  "+Server_Input=False"
  "+Settings_MaxPlayers=${RISINGWORLD_MAX_PLAYERS:-16}"
  "+Settings_PvP=${RISINGWORLD_PVP:-False}"
  "+Settings_PvE=True"
  "+Settings_PauseWhenEmpty=${RISINGWORLD_PAUSE_WHEN_EMPTY:-True}"
  "+World_Name=${RISINGWORLD_WORLD_NAME:-BipOps}"
  "+World_GameMode=${RISINGWORLD_GAME_MODE:-Survival}"
  "+World_WorldType=${RISINGWORLD_WORLD_TYPE:-Default}"
  "+World_Seed=${RISINGWORLD_SEED:-}"
  # Plugins start a Java VM with a 1 GB heap; off unless asked for.
  "+Plugins_Enabled=${RISINGWORLD_PLUGINS_ENABLED:-False}"
)

# The query webserver binds without SO_REUSEADDR, so a restart inside the same
# container (backup restore) fails with "Address already in use" while query
# connections from before the stop sit in TIME_WAIT. Wait for them to clear.
port_hex=$(printf '%04X' "$QUERY_PORT")
for _ in $(seq 1 90); do
  if ! awk -v p=":$port_hex" 'NR > 1 && substr($2, length($2) - 4) == p && $4 == "06" { found = 1 } END { exit !found }' \
    /proc/net/tcp /proc/net/tcp6 2>/dev/null; then
    break
  fi
  [ "$_" = 1 ] && echo "Waiting for old connections on query port ${QUERY_PORT} to close..."
  sleep 1
done

SERVER_PID=""
stop_server() {
  echo "Stopping Rising World server (saves on shutdown)..."
  [ -n "$SERVER_PID" ] && kill -TERM "$SERVER_PID" 2>/dev/null || true
  [ -n "$SERVER_PID" ] && wait "$SERVER_PID" || true
  exit 0
}
trap stop_server TERM INT

echo "Starting Rising World Dedicated Server (game port ${GAME_PORT}/udp, query port ${QUERY_PORT}/tcp)..."
# steamclient.so is loaded from linux64; without it on the library path Steam init fails.
export LD_LIBRARY_PATH="/game/linux64:/game${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
/gameservers/_shared/run-masked.sh RISINGWORLD_PASSWORD -- ./RisingWorldServer.x64 -batchmode -nographics "${ARGS[@]}" </dev/null &
SERVER_PID=$!
wait "$SERVER_PID"
