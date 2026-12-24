#!/bin/bash
set -e

# Everlast: Undying Tale dedicated server (native Linux .NET AOT build, headless,
# anonymous SteamCMD app 4268160). Ports, both UDP, same number inside and outside:
#   9003  - game   (EVERLAST_PORT)
#   27019 - query  (EVERLAST_QUERY_PORT, Steam server browser / A2S)
#
# Everything that must survive a restart lives in /game/everlast-data (the backupdir):
#   appsettings.json                      server settings; managed keys merged in below
#   Worlds/<world>/worldsettings.json     world settings; managed keys merged in below
#   Worlds/<world>/save/, save.json       the world (SQLite, generations listed in save.json)
# Logs (Worlds/<world>/server.log, server_bootstrap.log) are symlinked to /game/everlast-logs.

cd /game

DATA_DIR=/game/everlast-data
LOG_DIR=/game/everlast-logs
WORLD="${EVERLAST_WORLD:-World}"
# A folder name: keep it to safe characters so it can never escape DATA_DIR.
WORLD=$(printf '%s' "$WORLD" | tr -cd 'A-Za-z0-9_-')
[ -n "$WORLD" ] || WORLD=World
WORLD_DIR="$DATA_DIR/Worlds/$WORLD"
APPSETTINGS="$DATA_DIR/appsettings.json"
WORLDSETTINGS="$WORLD_DIR/worldsettings.json"
mkdir -p "$WORLD_DIR" "$LOG_DIR"

# Steamworks loads the 64-bit steamclient.so from ~/.steam/sdk64.
mkdir -p "$HOME/.steam/sdk64"
ln -sfn /game/linux64/steamclient.so "$HOME/.steam/sdk64/steamclient.so"

# --- Logs out of the backupdir ---------------------------------------------
# rsnapshot has no per-game excludes; rsync copies a symlink, not its target.
link_log() { # link_log <path in data dir> <file in LOG_DIR>
  if [ -f "$1" ] && [ ! -L "$1" ]; then cat "$1" >>"$LOG_DIR/$2"; rm -f "$1"; fi
  ln -sfn "$LOG_DIR/$2" "$1"
}
# Start each run on a fresh log; keep the previous one.
[ -s "$LOG_DIR/$WORLD.log" ] && mv -f "$LOG_DIR/$WORLD.log" "$LOG_DIR/$WORLD.previous.log"
[ -L "$WORLD_DIR/server.log" ] || rm -f "$WORLD_DIR/server.log"
: >"$LOG_DIR/$WORLD.log"
link_log "$WORLD_DIR/server.log" "$WORLD.log"
link_log "$DATA_DIR/server_bootstrap.log" "bootstrap.log"

# --- Settings -------------------------------------------------------------
num() { # num <value> <default> <min> <max>: a number clamped to [min,max]
  jq -n --arg v "$1" --argjson d "$2" --argjson lo "$3" --argjson hi "$4" \
    '($v | tonumber? // $d) | if . < $lo then $lo elif . > $hi then $hi else . end'
}
bool() { case "${1,,}" in true|1|yes|on) echo true ;; *) echo false ;; esac; }

PORT=$(num "${EVERLAST_PORT:-9003}" 9003 1 65535)
QUERY_PORT=$(num "${EVERLAST_QUERY_PORT:-27019}" 27019 1 65535)
NAME="${EVERLAST_SERVER_NAME:-BipOps Everlast Server}"
case "${EVERLAST_REGION:-Usa}" in
  1|[Ee][Uu]|[Ee]urope) LOCATION=1 ;;
  2|[Oo][Cc][Ee]|[Oo]ceania) LOCATION=2 ;;
  *) LOCATION=0 ;;
esac
PUBLIC=$(bool "${EVERLAST_PUBLIC:-true}")
MAX_PLAYERS=$(num "${EVERLAST_MAX_PLAYERS:-100}" 100 1 1000)
PASSWORD="${EVERLAST_PASSWORD:-}"
PVP=$(bool "${EVERLAST_PVP:-true}")
case "${EVERLAST_DEATH_PENALTY:-DeathContainer}" in
  KeepInventory) DEATH=KeepInventory ;;
  *) DEATH=DeathContainer ;;
esac
XP_RATE=$(num "${EVERLAST_XP_RATE:-1}" 1 0.1 10)
GATHER_RATE=$(num "${EVERLAST_GATHER_RATE:-1}" 1 0.1 10)
LOOT_RATE=$(num "${EVERLAST_LOOT_RATE:-1}" 1 0.1 10)
DIFFICULTY="${EVERLAST_DIFFICULTY:-Psychic}"
case "$DIFFICULTY" in
  Hylic|Psychic|Pneumonic|Pyrrhic|Sufferer|OneShot) ;;
  *) DIFFICULTY=Psychic ;;
esac
ADMINS=$(printf '%s' "${EVERLAST_ADMINS:-}" | tr -s ' ,;' ',' | tr -cd '0-9,' | sed 's/^,//; s/,$//')

# read_json <file>: the file as compact JSON, or {} (a broken file is kept aside).
read_json() {
  if [ -s "$1" ]; then
    if sed '1s/^\xEF\xBB\xBF//' "$1" | jq -ce 'objects' 2>/dev/null; then return; fi
    echo "$(basename "$1") is not valid JSON; keeping it as $(basename "$1").invalid" >&2
    cp -f "$1" "$1.invalid"
  fi
  echo '{}'
}

# appsettings.json: .NET config keys are case-insensitive and a file holding the
# same key twice (e.g. "port" and "Port") will not load, so every spelling of a
# managed key is dropped before it is set. Crash reports to the developer
# (Sentry) are turned off.
read_json "$APPSETTINGS" | jq \
  --arg name "$NAME" --argjson port "$PORT" --argjson qport "$QUERY_PORT" \
  --argjson loc "$LOCATION" --argjson public "$PUBLIC" \
  'def drop($keys): with_entries(select((.key | ascii_downcase) as $k | ($keys | index($k)) | not));
   def obj: if type == "object" then . else {} end;
   .NetworkConfig = ((.NetworkConfig | obj | drop(["name","port","queryport","location"]))
                     + {Name: $name, Port: $port, QueryPort: $qport, Location: $loc})
   | .LaunchConfig = ((.LaunchConfig | obj | drop(["advertiseserver"])) + {AdvertiseServer: $public})
   | .SentryConfig = ((.SentryConfig | obj | drop(["enabled"])) + {Enabled: false})
   | .Serilog = (.Serilog | obj)
   | .Serilog.MinimumLevel = ((.Serilog.MinimumLevel | obj | drop(["default"])) + {Default: "Information"})' \
  >"$APPSETTINGS.tmp"
mv -f "$APPSETTINGS.tmp" "$APPSETTINGS"

# worldsettings.json: the game keeps its own keys (OriginServerId, dates, newer
# settings); only the managed ones are set. Difficulty is fixed when the world is
# created, so it is only written before the first start of a world.
NEW_WORLD=false
[ -s "$WORLD_DIR/save.json" ] || NEW_WORLD=true
read_json "$WORLDSETTINGS" | jq \
  --arg name "${EVERLAST_WORLD_NAME:-$NAME}" --arg desc "${EVERLAST_DESCRIPTION:-}" \
  --argjson max "$MAX_PLAYERS" --arg password "$PASSWORD" --argjson pvp "$PVP" \
  --arg death "$DEATH" --argjson xp "$XP_RATE" --argjson gather "$GATHER_RATE" \
  --argjson loot "$LOOT_RATE" --arg admins "$ADMINS" \
  --argjson new "$NEW_WORLD" --arg difficulty "$DIFFICULTY" \
  '.DisplayName = $name | .Description = $desc | .MaxPlayers = $max
   | .ServerPassword = $password | .PvPEnabled = $pvp | .DeathPenalty = $death
   | .XpRate = $xp | .GatherRate = $gather | .LootRate = $loot | .Admins = $admins
   | if $new then .Difficulty = $difficulty else . end' \
  >"$WORLDSETTINGS.tmp"
mv -f "$WORLDSETTINGS.tmp" "$WORLDSETTINGS"

# --- Run --------------------------------------------------------------------
export LD_LIBRARY_PATH="/game/linux64${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
export DOTNET_ENVIRONMENT=standalone
export DOTNET_gcServer=0
# The config loader watches its JSON files with inotify. Every process of the
# same uid on the host shares the inotify instance limit (often 128), and the
# server dies at boot when it is used up. Poll the files instead.
export DOTNET_USE_POLLING_FILE_WATCHER=1
ulimit -c 0

ARGS=(--LaunchConfig:DataRoot="$DATA_DIR" --LaunchConfig:WorldName="$WORLD")
admin() { timeout 15 ./Raptor.Game --admin "$@" "${ARGS[@]}" 2>/dev/null; }
players() { admin status | jq -er '.status.players | length' 2>/dev/null; }

echo "Starting Everlast: name='$NAME' world='$WORLD' new_world=$NEW_WORLD port=$PORT query_port=$QUERY_PORT region=$LOCATION public=$PUBLIC max_players=$MAX_PLAYERS password=$([ -n "$PASSWORD" ] && echo set || echo none)"
[ -f version.json ] && echo "Server build: $(jq -r '.release // empty' version.json 2>/dev/null)"
echo "[BipOps] Players online 0/$MAX_PLAYERS"

# The log filter ignores TERM so the server keeps a reader while it saves and exits
# (a dead pipe would kill it mid-save). It masks anything that looks like a password.
./Raptor.Game --environment standalone "${ARGS[@]}" --LaunchConfig:SinglePlayerMode=false \
  > >(trap "" TERM INT; exec sed -u -E 's/([Pp]assword[^:=]*[:=] *)("?)[^",]+/\1\2***/g') 2>&1 &
SERVER_PID=$!

# Player count from the control socket, printed only when it changes.
(
  last=0
  while kill -0 "$SERVER_PID" 2>/dev/null; do
    sleep 30
    n=$(players) || continue
    if [ "$n" != "$last" ]; then
      echo "[BipOps] Players online $n/$MAX_PLAYERS"
      last=$n
    fi
  done
) &
POLL_PID=$!

# On SIGTERM the server saves and exits in about 1.5 s when nobody is online. With
# players online it first runs a 2 minute warning countdown, which is longer than
# any stop grace here; a second SIGTERM cancels the countdown ("Shutdown countdown
# cancelled - proceeding with immediate shutdown") so it saves straight away. s6
# and bip-stop-game signal the server directly as well, so this may be the second
# or third signal; repeats are harmless (measured on an empty world).
stop_server() {
  echo "Stopping Everlast server (it saves the world on SIGTERM)..."
  kill -TERM "$SERVER_PID" 2>/dev/null || true
  sleep 0.5
  kill -TERM "$SERVER_PID" 2>/dev/null || true
  wait "$SERVER_PID" 2>/dev/null || true
  kill "$POLL_PID" 2>/dev/null || true
  exit 0
}
trap stop_server TERM INT

set +e
wait "$SERVER_PID"
CODE=$?
set -e
kill "$POLL_PID" 2>/dev/null || true
echo "Everlast exited with code $CODE"
exit "$CODE"
