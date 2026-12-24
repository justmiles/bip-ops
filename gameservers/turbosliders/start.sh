#!/bin/bash
set -e

# Turbo Sliders Unlimited dedicated server (native Linux Unity/IL2CPP, headless).
# https://www.turbosliders.com/help/dedicated-servers and /game/README_server.txt
#   7755/udp - game (TSU_PORT)
#   7756/udp - Steam query / server list (TSU_QUERY_PORT), answers A2S
# Settings live in /game/config/game.json; this script merges the managed keys
# into it before every start and leaves everything else (in-game changes) alone.

cd /game

PORT="${TSU_PORT:-7755}"
QUERY_PORT="${TSU_QUERY_PORT:-7756}"
CONFIG_DIR=/game/config
GAME_JSON="$CONFIG_DIR/game.json"
LOG_DIR=/game/tsu-logs

# Steamworks looks for the 64-bit steamclient.so in ~/.steam/sdk64; without it
# InitGameServer returns false ("Steam not on?") and the server exits.
mkdir -p "$HOME/.steam/sdk64"
ln -sfn /game/linux64/steamclient.so "$HOME/.steam/sdk64/steamclient.so"

# Keep the game's logs out of the backed-up config folder: config/Logs becomes a
# symlink (rsync copies the link, not the files). Keep the 10 newest logs.
mkdir -p "$CONFIG_DIR" "$LOG_DIR"
if [ -d "$CONFIG_DIR/Logs" ] && [ ! -L "$CONFIG_DIR/Logs" ]; then
  mv "$CONFIG_DIR"/Logs/* "$LOG_DIR"/ 2>/dev/null || true
  rm -rf "$CONFIG_DIR/Logs"
fi
ln -sfn "$LOG_DIR" "$CONFIG_DIR/Logs"
ls -1t "$LOG_DIR"/log.*.txt 2>/dev/null | tail -n +11 | xargs -r rm -f

# --- Settings -------------------------------------------------------------
NAME="${TSU_SERVER_NAME:-BipOps Server}"
NAME="${NAME:0:16}"                       # the game allows 16 characters
INFO="${TSU_INFO:-}"
MAX_PLAYERS="${TSU_MAX_PLAYERS:-20}"
if ! [ "$MAX_PLAYERS" -ge 1 ] 2>/dev/null; then MAX_PLAYERS=20; fi
if [ "$MAX_PLAYERS" -gt 20 ]; then MAX_PLAYERS=20; fi
PASSWORD="${TSU_PASSWORD:-}"
ADMINS="${TSU_ADMINS:-}"

# game.json starts with a UTF-8 BOM, which jq rejects; strip it before parsing.
# If the file is missing or unreadable, start from an empty object: the game
# fills in every key it does not find.
CURRENT='{}'
if [ -s "$GAME_JSON" ]; then
  if CURRENT=$(sed '1s/^\xEF\xBB\xBF//' "$GAME_JSON" | jq -c . 2>/dev/null); then
    :
  else
    echo "game.json is not valid JSON; keeping it as game.json.invalid and starting fresh"
    cp -f "$GAME_JSON" "$GAME_JSON.invalid"
    CURRENT='{}'
  fi
fi

echo "$CURRENT" | jq \
  --arg name "$NAME" \
  --arg info "$INFO" \
  --argjson max "$MAX_PLAYERS" \
  --arg password "$PASSWORD" \
  --arg admins "$ADMINS" \
  --arg publicIP "${TSU_PUBLIC_IP:-}" \
  --argjson port "$PORT" \
  '.host = (.host // {})
   | .host.serverName = $name
   | .host.info = $info
   | .host.maxPlayers = $max
   | .host.password = $password
   | .host.passwordRequired = ($password != "")
   | .host.remoteAdmins = ((((.host.remoteAdmins // []) | map(tostring)) + ($admins | split(",") | map(gsub("^\\s+|\\s+$"; "")) | map(select(. != ""))))
                          | unique)
   | .host.connection = (.host.connection // {})
   | .host.connection.method = 1
   | .host.connection.publicPort = $port
   | (if $publicIP != "" then .host.connection.publicIP = $publicIP else . end)' \
  > "$GAME_JSON.tmp"
mv -f "$GAME_JSON.tmp" "$GAME_JSON"

ARGS=(
  -name "$NAME"
  -port "$PORT"
  -queryPort "$QUERY_PORT"
  -setup "${TSU_SETUP:-default}"
)
if [ "${TSU_PUBLIC:-true}" = "true" ]; then ARGS+=(-public); else ARGS+=(-hidden); fi
# shellcheck disable=SC2206
ARGS+=(${TSU_EXTRA_ARGS:-})

# --- Stopping ---------------------------------------------------------------
# Killing the server leaves players waiting for a timeout, so stop it the clean
# way: the server polls for autorun.src next to the executable (about every 5s)
# and runs it as an admin. s6 and bip-stop-game SIGTERM every bipops process,
# and Unity exits uncleanly on SIGTERM, so the server starts with TERM/INT
# *blocked* (pending signals do nothing) and this script turns the signal into /quit.
# The quit takes about 5s, longer than s6's default 3s KILL grace: run the
# container with S6_KILL_GRACETIME=10000 (bipops-ui sets it).
# Admin SteamIDs are written as strings: the game reads them and saves them back
# as numbers, and jq would round a 17-digit number it had to convert.
# When TERM is already pending the process crashes in its last teardown step,
# after the quit has run and game.json is saved. Do not hand the host a core dump
# on every stop.
ulimit -c 0
STOPPING=false
SERVER_PID=""
TAIL_PID=""
stop_server() {
  STOPPING=true
  [ -n "$SERVER_PID" ] || exit 0
  echo "Stopping Turbo Sliders Unlimited server (/quit)..."
  echo "/quit" > /game/autorun.src
  for _ in $(seq 1 40); do
    kill -0 "$SERVER_PID" 2>/dev/null || break
    sleep 0.25
  done
  if kill -0 "$SERVER_PID" 2>/dev/null; then
    echo "Server did not quit in time; killing it"
    kill -KILL "$SERVER_PID" 2>/dev/null || true
  fi
  rm -f /game/autorun.src
  exit 0
}
trap stop_server TERM INT

# Exit codes (README_server.txt): 0 Quit, 221 Restart, 222 Upgrade, 223 InitFailed,
# 224 Finished, 225 Error. An admin /quit, /quit /restart or /quit /upgrade, or the
# end of a session with restartSession off, relaunches the server; updates are
# installed by SteamCMD on every container start. Anything else stops the container.
while true; do
  rm -f /game/autorun.src
  MARK=$(date +%s)
  echo "Starting Turbo Sliders Unlimited: name='$NAME' port=$PORT query=$QUERY_PORT max_players=$MAX_PLAYERS"
  # Unity's stdout is engine noise (allocator stats); the game log is the useful
  # output. Keep stdout in a file and show its tail if the server fails.
  perl -MPOSIX -e 'sigprocmask(SIG_BLOCK, POSIX::SigSet->new(SIGTERM, SIGINT)) or die "sigprocmask: $!"; exec @ARGV or die "exec: $!"' \
    ./TSUs.x86_64 "${ARGS[@]}" > "$LOG_DIR/stdout.log" 2>&1 &
  SERVER_PID=$!

  # Follow this run's game log (config/Logs/log.<date>.<time>.txt) on stdout so
  # s6-log, Loki and svc-metrics see it. Mask any password the log echoes.
  (
    trap '' TERM INT
    LOG=""
    for _ in $(seq 1 120); do
      LOG=$(find "$LOG_DIR" -maxdepth 1 -name 'log.*.txt' -newermt "@$((MARK - 1))" 2>/dev/null | sort | tail -n 1)
      [ -n "$LOG" ] && break
      kill -0 "$SERVER_PID" 2>/dev/null || exit 0
      sleep 0.5
    done
    [ -n "$LOG" ] || exit 0
    exec tail -n +1 -F --pid="$SERVER_PID" "$LOG" 2>/dev/null \
      | sed -u -E 's/(password[^=:]*[=:] *).*/\1***/I'
  ) &
  TAIL_PID=$!

  set +e
  wait "$SERVER_PID"
  CODE=$?
  # wait returns early (>128) when a trapped signal arrives; the trap exits.
  set -e
  wait "$TAIL_PID" 2>/dev/null || true
  $STOPPING && exit 0

  case "$CODE" in
    0|221|222|224)
      echo "Server exited with code $CODE ($(cat /game/exitReason.rsn 2>/dev/null)); relaunching"
      sleep 2
      ;;
    *)
      echo "Server exited with code $CODE ($(cat /game/exitReason.rsn 2>/dev/null)); last output:"
      grep -v -E '^\s|memorysetup|^\[ALLOC' "$LOG_DIR/stdout.log" | tail -n 40 || true
      exit "$CODE"
      ;;
  esac
done
