#!/bin/bash
set -e

# Stationeers dedicated server launch script (native Linux, Unity).
# Port: 27016/UDP (game, STATIONEERS_GAME_PORT). Nothing else is bound.
#
# Saving: the Linux build has no console input (its console calls the
# Windows-only SetConsoleOutputCP and is never created; with -logFile it is
# disabled outright) and it does not save on SIGTERM. Progress is kept by the
# server's own saves instead:
#   - autosave every STATIONEERS_SAVE_INTERVAL seconds while players are on, and
#   - with AutoPauseServer on, an autosave when the last player leaves, after
#     which the world is paused. Autosave skips a paused world, and an empty
#     server is paused, so an empty server's save is always current.
# A stop while players are connected loses at most one save interval.

cd /game

SAVE_NAME="${STATIONEERS_SAVE_NAME:-BipOps}"
WORLD="${STATIONEERS_WORLD:-Lunar}"
DIFFICULTY="${STATIONEERS_DIFFICULTY:-Normal}"
LOG_FILE=/game/stationeers.log

SETTINGS=(
  StartLocalHost true
  ServerName "${STATIONEERS_SERVER_NAME:-BipOps Stationeers Server}"
  ServerMaxPlayers "${STATIONEERS_MAX_PLAYERS:-8}"
  GamePort "${STATIONEERS_GAME_PORT:-27016}"
  ServerVisible "${STATIONEERS_SERVER_VISIBLE:-true}"
  AutoSave true
  SaveInterval "${STATIONEERS_SAVE_INTERVAL:-120}"
  AutoPauseServer "${STATIONEERS_AUTO_PAUSE:-true}"
  UPNPEnabled false
)
# An empty value would shift the key/value pairs, so pass passwords only when set.
if [ -n "${STATIONEERS_PASSWORD}" ]; then
  SETTINGS+=(ServerPassword "${STATIONEERS_PASSWORD}")
fi
if [ -n "${STATIONEERS_ADMIN_PASSWORD}" ]; then
  SETTINGS+=(AdminPassword "${STATIONEERS_ADMIN_PASSWORD}")
fi

# Unity cannot write -logFile /dev/stdout as a non-root user, so log to a file
# and follow it. GPU shader warnings are harmless on a headless server and are
# dropped to keep the log readable.
: > "$LOG_FILE"
tail -n +1 -F "$LOG_FILE" 2>/dev/null \
  | /gameservers/_shared/mask-secrets STATIONEERS_PASSWORD STATIONEERS_ADMIN_PASSWORD \
  | grep --line-buffered -v -E 'Shader|subshaders|#pragma only_renderers|^\s*$' &
TAIL_PID=$!
trap 'kill "$TAIL_PID" 2>/dev/null || true' EXIT

SERVER_PID=""
stop_server() {
  echo "Stopping Stationeers server (last autosave is kept)..."
  [ -n "$SERVER_PID" ] && kill -TERM "$SERVER_PID" 2>/dev/null || true
  [ -n "$SERVER_PID" ] && wait "$SERVER_PID" || true
  exit 0
}
trap stop_server TERM INT

echo "Starting Stationeers Dedicated Server (save '${SAVE_NAME}', world ${WORLD})..."
# "-file start" loads the latest save of SAVE_NAME, or creates a new world with
# WORLD and DIFFICULTY when there is none, then saves it.
/gameservers/_shared/run-masked.sh STATIONEERS_PASSWORD STATIONEERS_ADMIN_PASSWORD -- ./rocketstation_DedicatedServer.x86_64 -batchmode -nographics -logFile "$LOG_FILE" \
  -file start "$SAVE_NAME" "$WORLD" "$DIFFICULTY" \
  -settings "${SETTINGS[@]}" &
SERVER_PID=$!
wait "$SERVER_PID"
