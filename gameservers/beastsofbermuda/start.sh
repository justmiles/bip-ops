#!/bin/bash
set -e

# Beasts of Bermuda dedicated server (native Linux, Unreal Engine 4).
# Steam app 882430 (anonymous SteamCMD); the Linux build lives under /game/LinuxServer.
#   7777/udp  - game port (BEASTSOFBERMUDA_PORT). The server advertises it in its EOS
#               session, so the public port must equal the container port.
#   27015/udp - Steam game server socket (BEASTSOFBERMUDA_QUERY_PORT). Steam auth only:
#               the server does not answer A2S on it.
# Not published: TCP 1985 (undocumented RCON-like listener) and 8888 (named by the
# wiki, but the current build binds nothing there).
# Settings come from Saved/Config/LinuxServer/Game.ini (rendered from config/Game.ini).

cd /game/LinuxServer

PORT="${BEASTSOFBERMUDA_PORT:-7777}"
QUERY_PORT="${BEASTSOFBERMUDA_QUERY_PORT:-27015}"
MAP="${BEASTSOFBERMUDA_MAP:-Forest_Island}"
GAME_MODE="${BEASTSOFBERMUDA_GAME_MODE:-Life_Cycle}"
MAX_PLAYERS="${BEASTSOFBERMUDA_MAX_PLAYERS:-32}"
# The server splits arguments on spaces; it shows "_" as a space in the browser.
SESSION_NAME="${BEASTSOFBERMUDA_SERVER_NAME:-BipOps Beasts of Bermuda Server}"
SESSION_NAME="${SESSION_NAME// /_}"

BIN_DIR=./BeastsOfBermuda/Binaries/Linux
LOG_DIR=./BeastsOfBermuda/Saved/Logs
LOG_FILE="$LOG_DIR/BeastsOfBermuda.log"

# Steam omits the executable bit on some installs.
chmod +x "$BIN_DIR/BeastsOfBermudaServer"
# Without steamclient.so next to the binary, SteamAPI_Init looks in ~/.steam/sdk64 and fails.
[ -e "$BIN_DIR/steamclient.so" ] || ln -s /usr/lib/steamcmd/linux64/steamclient.so "$BIN_DIR/steamclient.so"

ARGS=(
  BeastsOfBermuda
  -MapName "$MAP"
  -GameMode "$GAME_MODE"
  -SessionName "$SESSION_NAME"
  -NumPlayers "$MAX_PLAYERS"
  -Port="$PORT"
  -QueryPort="$QUERY_PORT"
  -log
)
# The server prints "-ServerPassword <redacted>" in its command line log line.
if [ -n "${BEASTSOFBERMUDA_PASSWORD:-}" ]; then
  ARGS+=(-ServerPassword "${BEASTSOFBERMUDA_PASSWORD// /_}")
fi
# shellcheck disable=SC2206
ARGS+=(${BEASTSOFBERMUDA_EXTRA_ARGS:-})

# UE block-buffers stdout when it is not a terminal, so the console output stalls
# (Loki would miss lines). Follow the -log file instead, starting from an empty file,
# and keep only the newest rotated logs UE leaves behind.
mkdir -p "$LOG_DIR"
rm -f "$LOG_FILE"
# shellcheck disable=SC2012
ls -t "$LOG_DIR"/BeastsOfBermuda-backup-*.log 2>/dev/null | tail -n +6 | xargs -r rm -f

# The server exits within about 2 seconds on SIGTERM but does not save the world, and
# its RCON is undocumented, so progress since the last autosave
# (BEASTSOFBERMUDA_AUTOSAVE_SECONDS, plus about 15s) is lost on stop.
echo "Starting Beasts of Bermuda server: map=$MAP mode=$GAME_MODE port=$PORT query=$QUERY_PORT"
"$BIN_DIR/BeastsOfBermudaServer" "${ARGS[@]}" >/dev/null &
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
