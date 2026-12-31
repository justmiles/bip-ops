#!/bin/bash
set -e

# OpenRA dedicated server launch script.
#
# install.sh puts the selected game's server (OPENRA_GAME: ra = Red Alert, cnc = Tiberian Dawn,
# d2k = Dune 2000) in /game/openra/<game>, replaced as a whole on an update. Everything kept lives
# in the server's support dir /game/openra-data/<game> (Engine.SupportDir), under the backupdir:
#   settings.yaml   written here at every start from the settings (not backed up: it holds the
#                   password, which is kept off the command line and out of the process list)
#   motd.txt        the message of the day, written here at every start
#   Replays/        match replays, when OPENRA_RECORD_REPLAYS is on (oldest deleted past
#                   OPENRA_REPLAY_LIMIT_MB)
#   Logs/           the server's own logs of its current run (rewritten at each launch)
#
# OpenRA keeps no world: a match lives only in the server's memory and in the players' games, so
# a stop or restart ends any match in progress. The lobby takes players again right after.
#
# The server never exits after a match: when the last player leaves a started match it prints
# "No one is playing, shutting down..." and opens a new lobby in the same process. If it exits
# anyway (a crash) this script starts it again within 5 s, so the platform does not see a stop;
# it gives up after 5 exits within 10 minutes.
#
# Ready and players: the manager asks the server for its game record over its LAN query
# (openra-info.py, UDP inside the container) until it answers, then prints
# "[bipops] OpenRA server ready". Every 30 s it prints "[bipops] Players online: N" (humans in a
# slot plus spectators; bots are not counted) on a change and every 10 minutes. Server output
# lines that start with "[bipops" are indented by one space, so no server line can fake them
# (and every server line starts with its own "[<time>]" anyway).
# Stop: the .NET runtime exits on SIGTERM right away; nothing is lost that a stop could save.

DIR=/gameservers/openra
log() { echo "[bipops] $*"; }

MOD=$(printf '%s' "${OPENRA_GAME:-ra}" | tr -dc 'a-z0-9')
case "$MOD" in
  ra) TITLE="Red Alert" ;;
  cnc) TITLE="Tiberian Dawn" ;;
  d2k) TITLE="Dune 2000" ;;
  *)
    log "WARNING: unknown OPENRA_GAME '$MOD' (ra, cnc or d2k); starting Red Alert."
    MOD=ra
    TITLE="Red Alert"
    ;;
esac
GAME="/game/openra/$MOD"
SUPPORT="/game/openra-data/$MOD"

cd /game

# --- Install check (update-game ignores install.sh's exit status) ----------------------
VERSION=""
[ -x "$GAME/OpenRA.Server" ] && [ -f "$GAME/.bipops-version" ] && VERSION=$(tr -dc 'a-z0-9-' <"$GAME/.bipops-version")
if [ -z "$VERSION" ]; then
  log "ERROR: OpenRA ($MOD) is not installed in $GAME (see the install log above)."
  exit 1
fi

mkdir -p "$SUPPORT/Logs"
chmod 700 /game/openra-data "$SUPPORT"

PORT="${OPENRA_PORT:-1234}"
[[ "$PORT" =~ ^[0-9]{1,5}$ ]] && [ "$PORT" -ge 1 ] && [ "$PORT" -le 65535 ] || PORT=1234

export DOTNET_USE_POLLING_FILE_WATCHER=1 DOTNET_CLI_TELEMETRY_OPTOUT=1
ulimit -c 0

# --- Start map ----------------------------------------------------------------------------
MAP_UID=""
MAP_QUERY="${OPENRA_MAP:-}"
MAP_QUERY="${MAP_QUERY//[$'\t\r\n']/ }"
if [ -n "${MAP_QUERY// /}" ]; then
  if MAP_PATH=$(python3 -I "$DIR/openra-config.py" findmap "$GAME/mods/$MOD" "$MAP_QUERY"); then
    MAP_UID=$(cd "$GAME" && ./OpenRA.Utility "$MOD" --map-hash "$MAP_PATH" 2>/dev/null | tail -n 1 | tr -dc '0-9a-f')
    [ "${#MAP_UID}" -eq 40 ] || MAP_UID=""
  fi
  if [ -n "$MAP_UID" ]; then
    log "Start map: $(basename "$MAP_PATH") ($MAP_UID)"
  else
    log "WARNING: no $TITLE lobby map is called '$MAP_QUERY'; the server picks a map."
  fi
fi

python3 -I "$DIR/openra-config.py" settings "$SUPPORT" "$PORT" "$MAP_UID"
log "OpenRA $VERSION, $TITLE ($MOD), TCP port $PORT"

# --- Replays ------------------------------------------------------------------------------
LIMIT_MB="${OPENRA_REPLAY_LIMIT_MB:-200}"
[[ "$LIMIT_MB" =~ ^[0-9]{1,6}$ ]] || LIMIT_MB=200
prune_replays() {
  [ -d "$SUPPORT/Replays" ] || return 0
  local total=0 size path
  # Newest first; delete everything past the limit.
  while IFS=' ' read -r _ size path; do
    total=$((total + size))
    if [ "$total" -gt $((LIMIT_MB * 1048576)) ]; then
      rm -f -- "$path" && log "Replay limit ${LIMIT_MB} MB: deleted ${path#"$SUPPORT"/}"
    fi
  done < <(find "$SUPPORT/Replays" -type f -name '*.orarep' -printf '%T@ %s %p\n' | sort -rn)
}

SERVER_PID=""
MANAGER_PID=""
STOPPING=0

# Manager: ready line once the server answers its LAN query, then every 30 s the player count
# (printed on a change and every 10 minutes) and the replay limit.
manager() {
  trap 'exit 0' TERM INT
  local info n last=-1 polls=0 ready=0
  while true; do
    if info=$(python3 -I "$DIR/openra-info.py" 127.0.0.1 "$PORT"); then
      if [ "$ready" = 0 ]; then
        log "OpenRA server ready: $TITLE lobby open, players can join on TCP port $PORT"
        ready=1
      fi
      n="${info#players=}"
      local p="${n%% *}"
      n="${info#* spectators=}"
      n=$((p + ${n%% *}))
      if [ "$n" != "$last" ] || [ $((polls % 20)) -eq 0 ]; then
        log "Players online: $n"
      fi
      last="$n"
      polls=$((polls + 1))
    fi
    prune_replays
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
  log "OpenRA stopped."
  exit 0
}
trap stop_server TERM INT

manager &
MANAGER_PID=$!

cd "$GAME"
set +e
EXITS=()
while true; do
  # Settings come from settings.yaml in the support dir; only the game and that dir are passed.
  ./OpenRA.Server Game.Mod="$MOD" Engine.SupportDir="$SUPPORT" \
    > >(exec sed -u 's/^\[bipops/ [bipops/') 2>&1 &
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
  log "The server exited (code $STATUS); starting it again in 5 s. Any match in progress has ended."
  sleep 5 &
  wait $!
  [ "$STOPPING" = 1 ] && break
done
wait "$MANAGER_PID" 2>/dev/null
exit 0
