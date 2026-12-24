#!/bin/bash
set -e

# Astro Colony dedicated server (native Linux, Unreal Engine 4.27).
# Steam app 2934900 (Linux server, anonymous SteamCMD).
#   27015/udp - Steam socket: A2S query and Steam P2P game traffic (ASTROCOLONY_QUERY_PORT)
#   7777/udp  - game port (ASTROCOLONY_PORT). With Steam up the server uses the Steam net
#               driver and binds no socket on it, but A2S advertises it, so map it 1:1.
# Settings come from Saved/Config/LinuxServer/ServerSettings.ini (rendered from
# config/ServerSettings.ini); the password lives only there, never on the command line.

cd /game

PORT="${ASTROCOLONY_PORT:-7777}"
QUERY_PORT="${ASTROCOLONY_QUERY_PORT:-27015}"
SERVER_NAME="${ASTROCOLONY_SERVER_NAME:-BipOps Astro Colony Server}"

BIN_DIR=./AstroColony/Binaries/Linux
LOG_DIR=./AstroColony/Saved/Logs
LOG_FILE="$LOG_DIR/AstroColony.log"

# Without steamclient.so Steam init fails and the server is not listed or joinable.
[ -e "$BIN_DIR/steamclient.so" ] || ln -s /usr/lib/steamcmd/linux64/steamclient.so "$BIN_DIR/steamclient.so"
chmod +x "$BIN_DIR/AstroColonyServer"

# UE block-buffers stdout when it is not a terminal, so the console output stalls for
# minutes (readiness and Loki would miss lines). Follow the -log file instead. Start
# from an empty file and keep only the newest rotated logs UE leaves behind.
mkdir -p "$LOG_DIR"
rm -f "$LOG_FILE"
# shellcheck disable=SC2012
ls -t "$LOG_DIR"/AstroColony-backup-*.log 2>/dev/null | tail -n +6 | xargs -r rm -f

# The server does not save on SIGTERM (it exits at once) and has no console or RCON,
# so progress since the last autosave (ASTROCOLONY_AUTOSAVE_MINUTES) is lost on stop.
echo "Starting Astro Colony server: port=$PORT query=$QUERY_PORT"
"$BIN_DIR/AstroColonyServer" AstroColony \
  -log \
  -Port="$PORT" \
  -QueryPort="$QUERY_PORT" \
  -SteamServerName="$SERVER_NAME" \
  >/dev/null &
SERVER_PID=$!

tail -n +1 -F --pid="$SERVER_PID" "$LOG_FILE" 2>/dev/null &
TAIL_PID=$!

trap 'kill -TERM "$SERVER_PID" 2>/dev/null || true' TERM INT
status=0
wait "$SERVER_PID" || status=$?
# A trapped signal interrupts the first wait; wait again for the real exit.
if kill -0 "$SERVER_PID" 2>/dev/null; then wait "$SERVER_PID" || status=$?; fi
sleep 1
kill "$TAIL_PID" 2>/dev/null || true
exit "$status"
