#!/bin/bash
set -e

# OpenRCT2 multiplayer server launch script.
#
# install.sh puts the official Linux build (cut down for a headless server) in /game/openrct2.
# /game/openrct2-data is OpenRCT2's user data dir (--user-data-path) and the backupdir:
#   save/bipops-park.park   the park, written by our plugin on every stop
#   save/autosave/          the game's autosaves (OPENRCT2_AUTOSAVE_MINUTES)
#   users.json, groups.json players (by key hash) and their groups; keys/ the server's key
#   config.ini              rewritten from the settings at every start (holds the join
#                           password: mode 600, not backed up)
#   plugin/                 our server plugin only, copied at every start (not backed up)
#   .park-version           newest OpenRCT2 version that ran the park (install.sh refuses older)
#
# Port: TCP $OPENRCT2_PORT (default 11753). The server is never listed on the public server
# list (advertise = false).
#
# Starting park: OpenRCT2 cannot make a new park without its graphical scenario editor, and
# the parks of the original games are not ours to ship. On a first start (no save yet) the
# park is either downloaded from OPENRCT2_PARK_URL (https only, public addresses only, 64 MB at
# most; checked by park-url.py) or made from the community park install.sh kept from the
# title sequence (CC BY 4.0): plugin/bipops-newpark.js runs it once in single player, removes
# every ride, guest, building and path, flattens a 128x128 map, places a park entrance with a
# guest spawn, and saves it as an empty "BipOps Park" (sandbox: no money, everything
# researched, all of that park's ride and scenery objects). A later start never replaces a
# park: it loads the newest save that OpenRCT2 can read (our stop save or an autosave).
#
# Server plugin (plugin/bipops-server.js, type "local": never sent to players): answers
# 127.0.0.1:$API_PORT/status with the player count (svc-metrics, strategy http; its first
# answer is the ready signal), saves the park on /save, and makes a player admin who types
# "!admin <OPENRCT2_ADMIN_PASSWORD>" in chat (the message is hidden from everyone).
#
# Stop: OpenRCT2 exits on SIGTERM without saving. It runs with TERM and INT blocked; the trap
# below asks the plugin for a save (written on the next game tick, ~0.2 s), then ends the
# server with SIGHUP.

GAME=/game/openrct2
BIN="$GAME/openrct2-cli"
DATA=/game/openrct2-data
SAVES="$DATA/save"
PARK_FILE="$SAVES/bipops-park.park"
GEN=/tmp/openrct2-newpark
API_PORT=11780

log() { echo "[bipops] $*"; }

# One-line text: drop control characters, cut to $2 bytes.
clean_text() { printf '%s' "$1" | tr -d '\000-\037\177' | head -c "$2"; }
# Quoted ini value, escaped the way OpenRCT2's own IniWriter does (\ and ").
ini_str() {
  local v="$1"
  v="${v//\\/\\\\}"
  v="${v//\"/\\\"}"
  printf '"%s"' "$v"
}
# uint VALUE DEFAULT MIN MAX
uint() {
  local v="${1//[[:space:]]/}"
  if [[ "$v" =~ ^[0-9]{1,10}$ ]] && [ "$((10#$v))" -ge "$3" ] && [ "$((10#$v))" -le "$4" ]; then
    echo "$((10#$v))"
  else
    echo "$2"
  fi
}
# A park file OpenRCT2 can read: parkinfo reads the whole file and fails on a cut one.
park_ok() {
  [ -s "$1" ] && (cd "$GAME" && HOME="$GEN" timeout 60 "$BIN" parkinfo objects "$1" >/dev/null 2>&1)
}

# A cut park makes OpenRCT2 abort; the host would keep the core.
ulimit -c 0
cd /game

# --- Install check (update-game ignores install.sh's exit status) ----------------------
VERSION=""
[ -x "$BIN" ] && [ -f "$GAME/.bipops-version" ] && VERSION=$(tr -dc '0-9A-Za-z.-' <"$GAME/.bipops-version")
if [ -z "$VERSION" ]; then
  log "ERROR: OpenRCT2 is not installed in $GAME (see the install log above)."
  exit 1
fi

# --- Settings ---------------------------------------------------------------------------
PORT=$(uint "${OPENRCT2_PORT:-11753}" 11753 1 65535)
NAME=$(clean_text "${OPENRCT2_SERVER_NAME:-BipOps OpenRCT2 Server}" 100)
DESCRIPTION=$(clean_text "${OPENRCT2_DESCRIPTION:-}" 500)
GREETING=$(clean_text "${OPENRCT2_GREETING:-}" 500)
PASSWORD=$(clean_text "${OPENRCT2_PASSWORD:-}" 100)
ADMIN_PASSWORD=$(clean_text "${OPENRCT2_ADMIN_PASSWORD:-}" 100)
MAX_PLAYERS=$(uint "${OPENRCT2_MAX_PLAYERS:-16}" 16 1 64)
case "${OPENRCT2_AUTOSAVE_MINUTES:-5}" in
1) AUTOSAVE=0 ;; 5) AUTOSAVE=1 ;; 15) AUTOSAVE=2 ;; 30) AUTOSAVE=3 ;; 60) AUTOSAVE=4 ;;
*)
  log "WARNING: OPENRCT2_AUTOSAVE_MINUTES must be 1, 5, 15, 30 or 60; using 5."
  AUTOSAVE=1
  ;;
esac
case "${OPENRCT2_DEFAULT_GROUP,,}" in
spectator) DEFAULT_GROUP=1 ;;
*) DEFAULT_GROUP=2 ;;
esac
[ -z "$NAME" ] && NAME="BipOps OpenRCT2 Server"

mkdir -p "$SAVES/autosave" "$DATA/plugin" "$GEN"
chmod 700 "$DATA/plugin"

# --- config.ini (rewritten at every start) -----------------------------------------------
umask 077
cat >"$DATA/config.ini" <<EOF
[general]
autosave = $AUTOSAVE
autosave_amount = 10

[network]
player_name = "Server"
default_port = $PORT
listen_address = ""
default_password = $(ini_str "$PASSWORD")
stay_connected = true
advertise = false
maxplayers = $MAX_PLAYERS
server_name = $(ini_str "$NAME")
server_description = $(ini_str "$DESCRIPTION")
server_greeting = $(ini_str "$GREETING")
known_keys_only = false
log_chat = false
log_server_actions = false
pause_server_if_no_clients = false
EOF
umask 022

# --- Our plugin only (players' plugins are not offered) -----------------------------------
find "$DATA/plugin" -mindepth 1 -delete
# ASCII-only JSON (-a): jq would leave U+2028/U+2029 raw, and JavaScript ends a line there, so a
# setting holding one could escape its string. Only the "var cfg = BIPOPS_CFG;" line is replaced.
CFG=$(jq -acn --argjson port "$API_PORT" --argjson gamePort "$PORT" --arg admin "$ADMIN_PASSWORD" \
  --argjson group "$DEFAULT_GROUP" '{port: $port, gamePort: $gamePort, saveName: "bipops-park", adminPassword: $admin, defaultGroup: $group}')
CFG="$CFG" perl -pe '$n += s/^(\s*var cfg = )BIPOPS_CFG;$/$1$ENV{CFG};/; END { exit($n == 1 ? 0 : 1) }' \
  /gameservers/openrct2/plugin/bipops-server.js >"$DATA/plugin/bipops-server.js" ||
  { log "ERROR: could not write the settings into the server plugin."; exit 1; }
chmod 600 "$DATA/plugin/bipops-server.js"

# --- Pick the park ------------------------------------------------------------------------
PARK=""
while read -r f; do
  if park_ok "$f"; then
    PARK="$f"
    break
  fi
  log "WARNING: $f cannot be read; trying an older save."
done < <(find "$SAVES" -maxdepth 2 -name '*.park' ! -name '.*' -printf '%T@ %p\n' | sort -r -n | cut -d' ' -f2-)

NEW_PARK=false
if [ -n "$PARK" ]; then
  log "Loading the newest readable save: ${PARK#$DATA/}"
elif [ -n "${OPENRCT2_PARK_URL//[[:space:]]/}" ]; then
  URL=$(clean_text "${OPENRCT2_PARK_URL//[[:space:]]/}" 2000)
  if ! read -r HOST HPORT IP EXT < <(python3 /gameservers/openrct2/park-url.py "$URL" 2>"$GEN/url-error"); then
    log "ERROR: $(cat "$GEN/url-error")"
    exit 1
  fi
  log "First start: downloading the starting park from https://$HOST ..."
  rm -f "$GEN/start".*
  if ! curl -fsS --proto '=https' --max-redirs 0 --max-filesize 67108864 --max-time 120 \
    --resolve "$HOST:$HPORT:$IP" -o "$GEN/start.$EXT" "$URL"; then
    log "ERROR: the park could not be downloaded (https only, no redirects, at most 64 MB)."
    exit 1
  fi
  if ! park_ok "$GEN/start.$EXT"; then
    log "ERROR: the downloaded file is not a park or scenario OpenRCT2 $VERSION can open."
    exit 1
  fi
  mkdir -p "$DATA/start"
  find "$DATA/start" -mindepth 1 -delete
  mv "$GEN/start.$EXT" "$DATA/start/start.$EXT"
  PARK="$DATA/start/start.$EXT"
  NEW_PARK=true
else
  log "First start: making an empty park..."
  rm -rf "$GEN/user"
  mkdir -p "$GEN/user/plugin"
  cp /gameservers/openrct2/plugin/bipops-newpark.js "$GEN/user/plugin/"
  (cd "$GAME" && exec timeout 300 stdbuf -oL -eL "$BIN" "$GAME/data/bipops/source.park" --headless \
    --user-data-path "$GEN/user" >"$GEN/newpark.log" 2>&1) &
  GEN_PID=$!
  for _ in $(seq 300); do
    grep -q "BIPOPS-GEN done\|BIPOPS-GEN failed" "$GEN/newpark.log" 2>/dev/null && break
    kill -0 "$GEN_PID" 2>/dev/null || break
    sleep 1
  done
  kill "$GEN_PID" 2>/dev/null || true
  wait "$GEN_PID" 2>/dev/null || true
  sed -n -e 's/\x1b\[[0-9;]*m//g' -e "s/^'BIPOPS-GEN \(.*\)'\$/[bipops] \1/p" "$GEN/newpark.log" || true
  if ! grep -q "BIPOPS-GEN done" "$GEN/newpark.log" || ! park_ok "$GEN/user/save/bipops-new.park"; then
    log "ERROR: the empty park could not be made."
    exit 1
  fi
  mv "$GEN/user/save/bipops-new.park" "$PARK_FILE"
  PARK="$PARK_FILE"
  NEW_PARK=true
fi

# --- Manager: ready line, park version, first save of a new park ------------------------
(
  trap 'exit 0' TERM INT
  until curl -fsS -m 2 "http://127.0.0.1:$API_PORT/status" >/dev/null 2>&1; do sleep 1; done
  echo "$VERSION" >"$DATA/.park-version"
  if [ "$NEW_PARK" == "true" ]; then
    curl -fsS -m 15 "http://127.0.0.1:$API_PORT/save" >/dev/null 2>&1 || log "WARNING: the first save of the new park failed."
  fi
  log "OpenRCT2 $VERSION ready: players can join on port $PORT"
) &
MANAGER_PID=$!

SERVER_PID=""
stop_server() {
  trap '' TERM INT
  log "Stop requested: saving the park..."
  kill "$MANAGER_PID" 2>/dev/null || true
  if kill -0 "$SERVER_PID" 2>/dev/null; then
    if curl -fsS -m 15 "http://127.0.0.1:$API_PORT/save" >/dev/null 2>&1; then
      log "Park saved."
    else
      log "WARNING: the stop save failed; the newest autosave will be loaded next time."
    fi
    kill -HUP "$SERVER_PID" 2>/dev/null || true
  fi
  wait "$SERVER_PID" 2>/dev/null || true
  log "OpenRCT2 stopped."
  exit 0
}
trap stop_server TERM INT

cd "$GAME"
log "+ openrct2-cli host ${PARK#$DATA/} --headless --port $PORT --user-data-path $DATA"
# TERM and INT blocked (survives exec): OpenRCT2 would quit on them without a save. stdout is
# line-buffered (stdbuf) so lines reach the log as they come. The filter drops colour codes
# and the plugin's quotes around its own "[bipops] ..." lines; chat is never printed.
run_openrct2() {
  exec perl -MPOSIX -e 'sigprocmask(SIG_BLOCK, POSIX::SigSet->new(SIGTERM, SIGINT)) or die "sigprocmask: $!"; exec @ARGV or die "exec: $!"' \
    stdbuf -oL -eL "$BIN" host "$PARK" --headless --port "$PORT" --user-data-path "$DATA" </dev/null \
    > >(trap "" TERM INT; exec sed -u -e 's/\x1b\[[0-9;]*m//g' -e "s/^'\(\[bipops\] .*\)'\$/\1/") 2>&1
}
run_openrct2 &
SERVER_PID=$!
set +e
wait "$SERVER_PID"
RC=$?
# A trapped TERM interrupts wait: stop_server exits from the trap.
kill "$MANAGER_PID" 2>/dev/null
log "OpenRCT2 exited on its own (code $RC)."
exit "$RC"
