#!/bin/bash
set -e

# The Front dedicated server (native Linux UE4, app 2334200).
# Ports (each must keep the same number outside: the server advertises the
# game port and the beacon port in its Steam session):
#   THEFRONT_PORT         UDP game        (default 5001)
#   THEFRONT_BEACON_PORT  UDP beacon      (default 5002)
#   THEFRONT_QUERY_PORT   UDP Steam query (default 27015)
#   THEFRONT_SHUTDOWN_PORT TCP shutdown service, bound to 127.0.0.1 only
#                          (default 5003); not published.
#
# Settings are command-line flags: the Linux server does not read a
# ServerConfig.ini (tested 2026-12-28 with ini-only settings: none applied).
# A stop needs no hook: SIGTERM logs "server going to saving and shutdown",
# saves the world and exits in about 2.5 s.

if [ ! -x /game/ProjectWar/Binaries/Linux/TheFrontServer ]; then
  echo "The Front server binary missing: the install is incomplete" >&2
  exit 1
fi

# The server must not run with /game as its root directory (the folder that
# holds ProjectWar/ and Engine/): from /game it crashes while loading the map
# ("Could not find SuperStruct BP_GameMode_Game_C to create
# BP_Test_GameMode_Game_C", after "Couldn't find file for package" errors),
# every time, while byte-identical files in a subfolder boot fine (tested
# 2026-12-28, 5 boots each way). UE seems to confuse the real path /game with
# its own /Game content root. SteamCMD can only install into /game, so run
# the server from a hardlinked copy of the tree in a subfolder (no extra disk).
# Rebuilt at every start so it always matches the installed files.
ROOT=/game/.server-root
rm -rf "$ROOT"
mkdir -p "$ROOT"
cp -al /game/ProjectWar /game/Engine "$ROOT"/
cd "$ROOT"
BIN="$ROOT/ProjectWar/Binaries/Linux/TheFrontServer"

# Steamworks game server API loads steamclient.so from ~/.steam/sdk64.
mkdir -p "$HOME/.steam/sdk64"
ln -sf /game/linux64/steamclient.so "$HOME/.steam/sdk64/steamclient.so"

# A crash would otherwise pipe a core dump to the Nomad host.
ulimit -c 0

USERDIR=/game/thefront
mkdir -p "$USERDIR"

MAXPLAYERS="${THEFRONT_MAX_PLAYERS:-10}"
[[ "$MAXPLAYERS" =~ ^[0-9]+$ ]] && [ "$MAXPLAYERS" -gt 0 ] || MAXPLAYERS=10

# Autosave interval: minutes in the catalog, seconds for the server.
SAVE_MIN="${THEFRONT_SAVE_MINUTES:-5}"
[[ "$SAVE_MIN" =~ ^[0-9]+$ ]] && [ "$SAVE_MIN" -ge 1 ] || SAVE_MIN=5
[ "$SAVE_MIN" -le 120 ] || SAVE_MIN=120

ARGS=(
  ProjectWar
  "ProjectWar_Start?DedicatedServer?MaxPlayers=${MAXPLAYERS}"
  -server -game -log
  -UserDir="$USERDIR"
  -ConfigServerName=bipops
  -ServerName="${THEFRONT_SERVER_NAME:-BipOps The Front Server}"
  -QueueThreshold="$MAXPLAYERS"
  -Port="${THEFRONT_PORT:-5001}"
  -BeaconPort="${THEFRONT_BEACON_PORT:-5002}"
  -QueryPort="${THEFRONT_QUERY_PORT:-27015}"
  -ShutDownServicePort="${THEFRONT_SHUTDOWN_PORT:-5003}"
  -SaveWorldInterval=$(( SAVE_MIN * 60 ))
  -Game.MaxFrameRate=35
)
# The password goes last (community guides: flags after it are not read).
# The server logs its whole command line: mask-secrets hides the value.
if [ -n "${THEFRONT_SERVER_PASSWORD:-}" ]; then
  ARGS+=(-ServerPassword="${THEFRONT_SERVER_PASSWORD}")
fi

# The server block-buffers stdout when it is not a terminal (the log file ran
# minutes ahead of stdout, so the ready line came late). Send stdout to
# /dev/null and follow the log file instead, through mask-secrets (the log
# holds the full command line, password included). The server renames the old
# log to ProjectWar-backup-<date>.log at start; move it away first so the tail
# never replays it, and keep the last 5.
LOG_DIR="$USERDIR/Saved/Logs"
LOG_FILE="$LOG_DIR/ProjectWar.log"
mkdir -p "$LOG_DIR"
[ -f "$LOG_FILE" ] && mv -f "$LOG_FILE" "$LOG_DIR/ProjectWar-backup-$(date +%Y.%m.%d-%H.%M.%S).log"
ls -t "$LOG_DIR"/ProjectWar-backup-*.log 2>/dev/null | tail -n +6 | xargs -r rm -f

echo "Starting The Front Dedicated Server..."
echo "+ $BIN ${ARGS[*]}" | /gameservers/_shared/mask-secrets THEFRONT_SERVER_PASSWORD
"$BIN" "${ARGS[@]}" >/dev/null 2>&1 &
SERVER_PID=$!

# The container stop TERMs every bipops process: keep the tail alive (an
# inherited ignore survives exec) so the save lines still reach the log; it
# exits with the server (--pid).
(trap '' TERM INT; exec tail -n +1 -F --pid="$SERVER_PID" "$LOG_FILE" 2>/dev/null) \
  | /gameservers/_shared/mask-secrets THEFRONT_SERVER_PASSWORD &

# SIGTERM makes the server save and exit by itself (about 2.5 s). A container
# stop (bip-stop-game) sends it TERM directly, so do not forward one: a second
# TERM during the save cut the log before "save game completed". Only wait.
trap ':' TERM INT
status=0
wait "$SERVER_PID" || status=$?
# A trapped signal interrupts the first wait; wait again for the real exit.
if kill -0 "$SERVER_PID" 2>/dev/null; then wait "$SERVER_PID" || status=$?; fi
sleep 1
exit "$status"
